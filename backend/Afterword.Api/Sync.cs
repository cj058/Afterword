using System.Security.Claims;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;

public record Change(Guid Id, string Entity, string EntityId, JsonElement Payload, long BaseVersion);
public record Stored(Guid Owner, long Cursor, Guid Id, string Entity, string EntityId,
    string Stream, long Version, string Json);
public record Receipt(Guid Id, string Status, long Version);

public partial class SyncDb(DbContextOptions<SyncDb> options) : DbContext(options)
{
    public DbSet<Stored> Events => Set<Stored>();
    protected override void OnModelCreating(ModelBuilder model)
    {
        BusinessModel(model);
        var events = model.Entity<Stored>();
        // 同账号并发写入会抢占同一个游标。复合主键保证只有一批能提交，另一批重试。
        events.HasKey(e => new { e.Owner, e.Cursor });
        events.HasIndex(e => new { e.Owner, e.Id }).IsUnique();
        events.Property(e => e.Stream).HasMaxLength(256);
        events.HasIndex(e => new { e.Owner, e.Stream, e.Version }).IsUnique();
    }
}

public static class Sync
{
    static readonly string[] Types = ["plan", "occurrence", "reschedule", "status", "activity", "word", "review", "progress"];
    public static Guid Owner(ClaimsPrincipal user) => Guid.Parse(user.FindFirst("sub")!.Value);

    public static async Task<IResult> Push(Change[] changes, ClaimsPrincipal user, SyncDb db, CancellationToken ct)
    {
        if (changes.Length is < 1 or > 100 || changes.Any(c =>
            c is null || c.Id == Guid.Empty || !Types.Contains(c.Entity) ||
            string.IsNullOrWhiteSpace(c.EntityId) || c.EntityId.Length > 120 ||
            c.BaseVersion < 0 || c.Payload.ValueKind != JsonValueKind.Object ||
            !c.Payload.EnumerateObject().Any() || c.Payload.GetRawText().Length > 32000))
            return Results.BadRequest();
        var owner = Owner(user);
        var history = db.Events.Where(e => e.Owner == owner);
        var cursor = await history.MaxAsync(e => (long?)e.Cursor, ct) ?? 0;
        var pending = new Dictionary<Guid, Stored>();
        var versions = new Dictionary<string, long>();
        var receipts = new List<Receipt>();
        foreach (var c in changes)
        {
            var json = c.Payload.GetRawText();
            // 同批新增事件尚未落库，必须先查内存，否则重试会重复执行复习排期等副作用。
            var prior = pending.GetValueOrDefault(c.Id) ??
                await history.SingleOrDefaultAsync(e => e.Id == c.Id, ct);
            if (prior != null)
            {
                var same = prior.Entity == c.Entity && prior.EntityId == c.EntityId &&
                    prior.Version - 1 == c.BaseVersion && prior.Json == json;
                receipts.Add(new(c.Id, same ? "duplicate" : "id_reused", prior.Version));
                continue;
            }
            // 编辑、改期和状态变更操作同一个任务，必须共用版本号才能发现跨设备冲突。
            var kind = c.Entity is "reschedule" or "status" ? "occurrence" : c.Entity;
            var stream = kind + "/" + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(c.EntityId)));
            if (!versions.TryGetValue(stream, out var version))
                version = await history.Where(e => e.Stream == stream).MaxAsync(e => (long?)e.Version, ct) ?? 0;
            if (version != c.BaseVersion)
            {
                receipts.Add(new(c.Id, "conflict", version));
                continue;
            }
            if (!await Projection.Apply(db, owner, c, version + 1, ct))
                return Results.UnprocessableEntity(new { invalidEvent = c.Id, batchRejected = true });
            versions[stream] = ++version;
            var row = new Stored(owner, ++cursor, c.Id, c.Entity, c.EntityId, stream, version, json);
            pending.Add(c.Id, row);
            db.Events.Add(row);
            receipts.Add(new(c.Id, "accepted", version));
        }
        // 业务表与事件一次提交。校验失败直接返回，不能让拉取端读到未生效的事件。
        try { await db.SaveChangesAsync(ct); }
        catch (DbUpdateException)
        {
            if (await history.AnyAsync(e => e.Cursor > cursor - pending.Count, ct))
                return Results.Conflict(new { retryBatch = true });
            throw;
        }
        return Results.Ok(receipts);
    }

    public static async Task<IResult> Pull(long? cursor, int? limit, ClaimsPrincipal user, SyncDb db, CancellationToken ct)
    {
        if (cursor < 0 || limit is < 1 or > 100) return Results.BadRequest();
        var owner = Owner(user);
        var after = cursor ?? 0;
        var size = limit ?? 50;
        var rows = await db.Events.AsNoTracking().Where(e => e.Owner == owner && e.Cursor > after)
            .OrderBy(e => e.Cursor).Take(size + 1).ToListAsync(ct);
        var items = rows.Take(size).Select(e => new { e.Cursor, e.Id, e.Entity, e.EntityId,
            e.Version, payload = JsonSerializer.Deserialize<JsonElement>(e.Json) }).ToArray();
        return Results.Ok(new { items, nextCursor = items.LastOrDefault()?.Cursor ?? after, hasMore = rows.Count > size });
    }
}
