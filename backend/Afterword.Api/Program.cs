using Microsoft.AspNetCore.RateLimiting;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.EntityFrameworkCore;
using Microsoft.IdentityModel.Tokens;
using Volo.Abp.AspNetCore.Mvc;
using Volo.Abp.Modularity;

var builder = WebApplication.CreateBuilder(args);
await builder.Services.AddApplicationAsync<AfterwordModule>();
var config = builder.Configuration;
var local = builder.Environment.IsDevelopment() && config.GetValue<bool>("LocalSqlite");
if (local)
{
    builder.Logging.ClearProviders().AddConsole();
    builder.Services.AddDataProtection().UseEphemeralDataProtectionProvider();
    builder.Services.Configure<Microsoft.AspNetCore.DataProtection.KeyManagement.KeyManagementOptions>(
        options => options.XmlRepository = new TestKeyStore());
}
var connection = config.GetConnectionString("Afterword")
    ?? throw new InvalidOperationException("Set ConnectionStrings__Afterword");
builder.Services.AddDbContext<SyncDb>(options =>
{
    if (local) options.UseSqlite(connection);
    else options.UseMySQL(connection);
});
var key = Convert.FromBase64String(config["Auth:Key"] ?? "");
if (key.Length < 32) throw new InvalidOperationException("Auth__Key requires at least 32 random bytes in Base64");
builder.Services.AddAuthentication(JwtBearerDefaults.AuthenticationScheme).AddJwtBearer(options =>
{
    options.Events = new JwtBearerEvents
    {
        OnTokenValidated = async context =>
        {
            var user = context.Principal!;
            if (!Guid.TryParse(user.FindFirst("sub")?.Value, out var id) ||
                !Guid.TryParse(user.FindFirst("stamp")?.Value, out var stamp) ||
                !await context.HttpContext.RequestServices.GetRequiredService<SyncDb>().Accounts
                    .AnyAsync(x => x.Id == id && x.Stamp == stamp, context.HttpContext.RequestAborted))
                context.Fail("Invalid session");
        }
    };
    options.MapInboundClaims = false;
    options.TokenValidationParameters = new()
    {
        ValidIssuer = "afterword", ValidAudience = "afterword-api",
        IssuerSigningKey = new SymmetricSecurityKey(key),
        ValidAlgorithms = [SecurityAlgorithms.HmacSha256],
        ClockSkew = TimeSpan.FromSeconds(20)
    };
});
builder.Services.AddAuthorization(options => options.AddPolicy("sync", policy =>
    policy.RequireAuthenticatedUser().RequireClaim("scope", "sync")
        .RequireAssertion(ctx => Guid.TryParse(ctx.User.FindFirst("sub")?.Value, out var id) && id != Guid.Empty)));
builder.WebHost.ConfigureKestrel(options => options.Limits.MaxRequestBodySize = 1024 * 1024);
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = 429;
    options.AddPolicy("auth", context => System.Threading.RateLimiting.RateLimitPartition.GetFixedWindowLimiter(
        context.Connection.RemoteIpAddress?.ToString() ?? "local",
        _ => new() { PermitLimit = 20, Window = TimeSpan.FromMinutes(1) }));
});
var app = builder.Build();
await app.InitializeApplicationAsync();
if (args.Contains("--schema"))
{
    using var scope = app.Services.CreateScope();
    Console.WriteLine(scope.ServiceProvider.GetRequiredService<SyncDb>().Database.GenerateCreateScript());
    return;
}
if (args.Contains("--init-db") && !local)
    throw new InvalidOperationException("Use the versioned MySQL scripts in backend/ instead.");
if (local)
{
    using var scope = app.Services.CreateScope();
    var db = scope.ServiceProvider.GetRequiredService<SyncDb>();
    await db.Database.EnsureCreatedAsync();
    // 只有本地 SQLite 集成测试使用临时绑定码，生产由管理员独立签发。
    if (config["TestPairHash"] is { Length: 64 } hash && !await db.Accounts.AnyAsync())
    {
        db.Accounts.Add(new() { Id = Guid.NewGuid(), Name = "admin", Hash = "device-only" });
        db.Devices.Add(new() { CodeHash = hash, ExpiresUtc = DateTime.UtcNow.AddMinutes(5) });
        await db.SaveChangesAsync();
    }
    if (args.Contains("--init-db")) return;
}
app.UseRouting();
app.UseRateLimiter();
app.UseAuthentication();
app.MapAccounts(key);
app.MapBusiness();
app.UseAuthorization();
app.MapGet("/health/live", () => Results.Ok());
app.MapGet("/health/ready", async (SyncDb db, CancellationToken ct) =>
{
    try
    {
        await db.Events.AnyAsync(ct);
        await db.Accounts.AnyAsync(ct);
        return Results.Ok();
    }
    catch (Exception) when (!ct.IsCancellationRequested) { return Results.StatusCode(503); }
});
var sync = app.MapGroup("/api/sync").RequireAuthorization("sync");
sync.MapPost("/push", Sync.Push);
sync.MapGet("/pull", Sync.Pull);
await app.RunAsync();

[DependsOn(typeof(AbpAspNetCoreMvcModule))]
public class AfterwordModule : AbpModule { }




internal sealed class TestKeyStore : Microsoft.AspNetCore.DataProtection.Repositories.IXmlRepository
{
    private readonly System.Collections.Concurrent.ConcurrentBag<System.Xml.Linq.XElement> keys = new();
    public IReadOnlyCollection<System.Xml.Linq.XElement> GetAllElements() => keys.ToArray();
    public void StoreElement(System.Xml.Linq.XElement element, string friendlyName) => keys.Add(element);
}
