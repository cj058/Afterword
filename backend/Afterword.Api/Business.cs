using Microsoft.EntityFrameworkCore;
using System.Text.Json.Serialization;

public class Account
{
    public Guid Id { get; set; }
    public string Name { get; set; } = "";
    [JsonIgnore] public string Hash { get; set; } = "";
    [JsonIgnore] public Guid Stamp { get; set; } = Guid.NewGuid();
}

public interface IItem
{
    Guid Owner { get; set; }
    string Id { get; set; }
}

public class Plan : IItem
{
    public Guid Owner { get; set; }
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    public string Kind { get; set; } = "";
    public string Book { get; set; } = "";
    public string Exercise { get; set; } = "";
    public int Target { get; set; }
    public string? Time { get; set; }
    public DateOnly Start { get; set; }
    public string RepeatDays { get; set; } = "";
}

public class Occurrence : IItem
{
    public Guid Owner { get; set; }
    public string Id { get; set; } = "";
    public string PlanId { get; set; } = "";
    public string Title { get; set; } = "";
    public int Target { get; set; }
    public DateOnly Week { get; set; }
    public DateOnly? Date { get; set; }
    public string Status { get; set; } = "pending";
    public long Version { get; set; }
}

public class ActivityLog : IItem
{
    public Guid Owner { get; set; }
    public string Id { get; set; } = "";
    public string? OccurrenceId { get; set; }
    public string Kind { get; set; } = "";
    public string Title { get; set; } = "";
    public DateTime OccurredUtc { get; set; }
    public int Minutes { get; set; }
    public int? StartPage { get; set; }
    public int? EndPage { get; set; }
    public double? Distance { get; set; }
    public string Note { get; set; } = "";
    public long Version { get; set; }
}

public class Word : IItem
{
    public Guid Owner { get; set; }
    public string Id { get; set; } = "";
    public string Meaning { get; set; } = "";
    public string SentenceId { get; set; } = "";
    public DateTime DueUtc { get; set; }
    public int IntervalDays { get; set; }
    public long Version { get; set; }
}

public class Review : IItem
{
    public Guid Owner { get; set; }
    public string Id { get; set; } = "";
    public string WordId { get; set; } = "";
    public int Rating { get; set; }
    public DateTime ReviewedUtc { get; set; }
    public DateTime NextDueUtc { get; set; }
    public string Scheduler { get; set; } = "afterword-interval-v1";
}

public class Progress : IItem
{
    public Guid Owner { get; set; }
    public string Id { get; set; } = "";
    public int PositionMs { get; set; }
    public int FurthestMs { get; set; }
    public long Version { get; set; }
}

public partial class SyncDb
{
    public DbSet<Account> Accounts => Set<Account>();
    public DbSet<Plan> Plans => Set<Plan>();
    public DbSet<Occurrence> Occurrences => Set<Occurrence>();
    public DbSet<ActivityLog> Activities => Set<ActivityLog>();
    public DbSet<Word> Words => Set<Word>();
    public DbSet<Review> Reviews => Set<Review>();
    public DbSet<Progress> Progress => Set<Progress>();

    void BusinessModel(ModelBuilder model)
    {
        model.Entity<Account>().Property(a => a.Name).HasMaxLength(48);
        model.Entity<Account>().HasIndex(a => a.Name).IsUnique();
        void Item<T>() where T : class, IItem
        {
            var item = model.Entity<T>();
            item.HasKey(x => new { x.Owner, x.Id });
            item.Property(x => x.Id).HasMaxLength(120);
            item.HasOne<Account>().WithMany().HasForeignKey(x => x.Owner).OnDelete(DeleteBehavior.Restrict);
        }
        Item<Plan>(); Item<Occurrence>(); Item<ActivityLog>(); Item<Word>(); Item<Review>(); Item<Progress>();
        // 关联键包含 Owner，数据库也能阻止引用另一账号下同名的计划、任务或单词。
        model.Entity<Occurrence>().HasOne<Plan>().WithMany()
            .HasForeignKey(x => new { x.Owner, x.PlanId }).OnDelete(DeleteBehavior.Restrict);
        model.Entity<ActivityLog>().HasOne<Occurrence>().WithMany()
            .HasForeignKey(x => new { x.Owner, x.OccurrenceId }).OnDelete(DeleteBehavior.Restrict);
        model.Entity<Review>().HasOne<Word>().WithMany()
            .HasForeignKey(x => new { x.Owner, x.WordId }).OnDelete(DeleteBehavior.Restrict);
        model.Entity<Occurrence>().HasIndex(x => new { x.Owner, x.Week });
        model.Entity<ActivityLog>().HasIndex(x => new { x.Owner, x.OccurredUtc });
        model.Entity<Word>().HasIndex(x => new { x.Owner, x.DueUtc });
        model.Entity<Review>().HasIndex(x => new { x.Owner, x.ReviewedUtc });
        if (!Database.IsSqlite())
            foreach (var type in model.Model.GetEntityTypes().Where(t => typeof(IItem).IsAssignableFrom(t.ClrType)))
                foreach (var prop in type.GetProperties().Where(p => p.ClrType == typeof(string) && p.Name.EndsWith("Id")))
                    prop.SetCollation("utf8mb4_0900_bin");
    }
}
