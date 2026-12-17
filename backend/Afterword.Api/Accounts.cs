using Microsoft.AspNetCore.Identity;
using Microsoft.IdentityModel.Tokens;
using Microsoft.EntityFrameworkCore;
using System.IdentityModel.Tokens.Jwt;
using System.Security.Claims;
using System.Text.RegularExpressions;

public record Credentials(string Name, string Password, string? DeviceKey = null, string? PairCode = null);
public static class Accounts
{
    static readonly PasswordHasher<Account> Hasher = new();
    static readonly Account Dummy = new();
    static readonly string DummyHash = Hasher.HashPassword(Dummy, Guid.NewGuid().ToString());

    public static void MapAccounts(this WebApplication app, byte[] key)
    {
        var auth = app.MapGroup("/api/auth").RequireRateLimiting("auth");
        auth.MapPost("/register", async (Credentials input, SyncDb db, CancellationToken ct) =>
        {
            var name = input.Name?.Trim().ToLowerInvariant();
            if (name == "admin" || name == null || !Regex.IsMatch(name, @"\A[a-z0-9_.-]{3,48}\z") ||
                input.Password is not { Length: >= 12 and <= 128 } || string.IsNullOrWhiteSpace(input.Password))
                return Results.BadRequest();
            var account = new Account { Id = Guid.NewGuid(), Name = name };
            account.Hash = Hasher.HashPassword(account, input.Password);
            db.Accounts.Add(account);
            try { await db.SaveChangesAsync(ct); }
            catch (DbUpdateException)
            {
                if (await db.Accounts.AnyAsync(a => a.Name == name, ct)) return Results.Conflict();
                throw;
            }
            return Results.Ok(account);
        });
        auth.MapPost("/login", async (Credentials input, SyncDb db, CancellationToken ct) =>
        {
            if (input.Name is not {Length: <= 48} || input.Password is not {Length: <= 128})
                return Results.Unauthorized();
            var name = input.Name.Trim().ToLowerInvariant();
            var user = await db.Accounts.SingleOrDefaultAsync(a => a.Name == name, ct);
            if (name == "admin")
            {
                // admin 仅是个人数据的归属账号，不能通过密码或公开注册获取。
                if (user == null || user.Hash != "device-only" || input.DeviceKey == null ||
                    !await DeviceBinding.Verify(db, input.DeviceKey, input.PairCode, ct))
                    return Results.Unauthorized();
            }
            else
            {
                var result = Hasher.VerifyHashedPassword(user ?? Dummy, user?.Hash ?? DummyHash, input.Password);
                if (user == null || result == PasswordVerificationResult.Failed) return Results.Unauthorized();
            }
            var expires = DateTime.UtcNow.AddHours(1);
            var token = new JwtSecurityToken("afterword", "afterword-api",
                [new("sub", user.Id.ToString()), new("scope", "sync"), new("stamp", user.Stamp.ToString())],
                expires: expires, signingCredentials: new(new SymmetricSecurityKey(key), SecurityAlgorithms.HmacSha256));
            return Results.Ok(new { accessToken = new JwtSecurityTokenHandler().WriteToken(token), expires });
        });
        app.MapGet("/api/me", async (ClaimsPrincipal user, SyncDb db) =>
            await db.Accounts.FindAsync(Sync.Owner(user))).RequireAuthorization("sync");
        app.MapPost("/api/auth/logout", async (ClaimsPrincipal user, SyncDb db, CancellationToken ct) =>
        {
            var account = await db.Accounts.FindAsync([Sync.Owner(user)], ct);
            if (account == null) return Results.Unauthorized();
            // 登录令牌携带账号当前的 Stamp。轮换后该账号在所有设备上的旧令牌立即失效。
            account.Stamp = Guid.NewGuid();
            await db.SaveChangesAsync(ct);
            return Results.NoContent();
        }).RequireAuthorization("sync");
    }
}
