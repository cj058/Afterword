using System.Security.Claims;
using Microsoft.EntityFrameworkCore;
using System.Text.Json;

public record WriteRequest(Guid Id, string EntityId, long BaseVersion, JsonElement Payload);

public static class Routes
{
    public static void MapBusiness(this WebApplication app)
    {
        var api = app.MapGroup("/api").RequireAuthorization("sync");
        void Resource<T>(string route, string entity) where T : class, IItem
        {
            api.MapPost(route, (WriteRequest body, ClaimsPrincipal user, SyncDb db, CancellationToken ct) =>
                Sync.Push([new(body.Id, entity, body.EntityId, body.Payload, body.BaseVersion)], user, db, ct));
            api.MapGet(route, async (int? offset, int? limit, string? id, ClaimsPrincipal user, SyncDb db, CancellationToken ct) =>
            {
                if (offset < 0 || limit is < 1 or > 100) return Results.BadRequest();
                var owner = Sync.Owner(user);
                var query = db.Set<T>().AsNoTracking().Where(x => x.Owner == owner);
                if (id != null) query = query.Where(x => x.Id == id);
                return Results.Ok(await query.OrderBy(x => x.Id).Skip(offset ?? 0).Take(limit ?? 50).ToListAsync(ct));
            });
        }
        Resource<Plan>("/plans", "plan");
        Resource<Occurrence>("/occurrences", "occurrence");
        Resource<ActivityLog>("/activities", "activity");
        Resource<Word>("/words", "word");
        Resource<Review>("/reviews", "review");
        Resource<Progress>("/progress", "progress");
        foreach (var action in new[] { "status", "reschedule" })
            api.MapPost("/occurrences/" + action, (WriteRequest body, ClaimsPrincipal user, SyncDb db, CancellationToken ct) =>
                Sync.Push([new(body.Id, action, body.EntityId, body.Payload, body.BaseVersion)], user, db, ct));
        api.MapGet("/words/due", async (ClaimsPrincipal user, SyncDb db, CancellationToken ct) =>
        {
            var owner = Sync.Owner(user);
            var now = DateTime.UtcNow;
            return await db.Words.AsNoTracking().Where(x => x.Owner == owner && x.DueUtc <= now)
                .OrderBy(x => x.DueUtc).ThenBy(x => x.Id).Take(50).ToListAsync(ct);
        });
        api.MapGet("/week", Week);
    }

    static async Task<IResult> Week(DateOnly week, int? utcOffsetMinutes, ClaimsPrincipal user, SyncDb db, CancellationToken ct)
    {
        if (!Projection.ValidWeek(week) || utcOffsetMinutes is < -840 or > 840) return Results.BadRequest();
        var owner = Sync.Owner(user);
        var from = week.ToDateTime(TimeOnly.MinValue, DateTimeKind.Utc).AddMinutes(-(utcOffsetMinutes ?? 480));
        var to = from.AddDays(7);
        var plans = await db.Plans.AsNoTracking().Where(x => x.Owner == owner && x.RepeatDays != "" &&
            x.Start < week.AddDays(7)).ToListAsync(ct);
        var tasks = await db.Occurrences.AsNoTracking().Where(x => x.Owner == owner && x.Week == week).ToListAsync(ct);
        // 改期后的任务可能已移到其他周。跨周查原始 ID，避免把它再次生成到原来的日期。
        foreach (var chunk in plans.SelectMany(p => Projection.Expand(p, week)).Chunk(100))
        {
            var ids = chunk.Select(x => x.Id).ToArray();
            var saved = await db.Occurrences.Where(x => x.Owner == owner && ids.Contains(x.Id))
                .Select(x => x.Id).ToListAsync(ct);
            tasks.AddRange(chunk.Where(x => !saved.Contains(x.Id)));
        }
        var logs = await db.Activities.AsNoTracking().Where(x => x.Owner == owner &&
            x.OccurredUtc >= from && x.OccurredUtc < to).OrderBy(x => x.OccurredUtc).ToListAsync(ct);
        return Results.Ok(new { week, tasks = tasks.OrderBy(x => x.Date).ThenBy(x => x.Id),
            completed = tasks.Count(x => x.Status == "completed"), minutes = logs.Sum(x => (long)x.Minutes), activities = logs });
    }
}
