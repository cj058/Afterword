using System.ComponentModel.DataAnnotations;
using System.Security.Cryptography;
using System.Text;
using Microsoft.EntityFrameworkCore;

public class DeviceBinding
{
    [Key, MaxLength(64)] public string CodeHash { get; set; } = "";
    [ConcurrencyCheck, MaxLength(64)] public string? DeviceHash { get; set; }
    public DateTime ExpiresUtc { get; set; }

    static string Digest(string value) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value)));

    public static async Task<bool> Verify(SyncDb db, string secret, string? code, CancellationToken ct)
    {
        if (secret.Length != 64 || !secret.All(char.IsAsciiHexDigit)) return false;
        var hash = Digest(secret);
        // 首次绑定响应可能丢失。已经持有同一设备密钥时可以直接重试。
        if (await db.Devices.AnyAsync(d => d.DeviceHash == hash, ct)) return true;
        if (code is not { Length: 24 }) return false;
        var row = await db.Devices.FindAsync([Digest(code)], ct);
        if (row == null || row.DeviceHash != null || row.ExpiresUtc <= DateTime.UtcNow) return false;
        // 更新条件包含原来的空指纹，同时提交同一绑定码时只允许一台设备成功。
        row.DeviceHash = hash;
        try { await db.SaveChangesAsync(ct); }
        catch (DbUpdateConcurrencyException) { return false; }
        return true;
    }
}

public partial class SyncDb
{
    public DbSet<DeviceBinding> Devices => Set<DeviceBinding>();
}
