using Microsoft.EntityFrameworkCore;
using System.Text.Json;

public record Input(string? Title, string? Kind, string? Book, string? Exercise, string? Time,
    int? Target, DateOnly? Week, DateOnly? Date, int[]? RepeatDays, string? Status,
    string? OccurrenceId, DateTimeOffset? OccurredAt, int? Minutes, int? StartPage, int? EndPage,
    double? Distance, string? Note, bool Finish, string? Word, string? SentenceId, string? Meaning,
    int? Rating, DateTimeOffset? ReviewedAt, string? Scheduler, int? PositionMs, int? FurthestMs);

public static class Projection
{
    static readonly string[] Kinds = ["general", "reading", "exercise", "english"];
    static bool ValidTitle(string? value) => !string.IsNullOrWhiteSpace(value) && value.Length <= 256;
    public static bool ValidWeek(DateOnly? week) => week is { DayOfWeek: DayOfWeek.Monday, Year: >= 1900 and <= 9900 };
    static bool InWeek(Input x) => ValidWeek(x.Week) &&
        (x.Date == null || x.Date.Value.DayNumber - x.Week!.Value.DayNumber is >= 0 and <= 6);
    public static IEnumerable<Occurrence> Expand(Plan p, DateOnly week, DateOnly? once = null)
    {
        var dates = p.RepeatDays.Length == 0 ? new DateOnly?[] { once } :
            p.RepeatDays.Split(',').Select(d => week.AddDays(int.Parse(d) - 1))
                .Where(d => d >= p.Start).Cast<DateOnly?>();
        foreach (var date in dates)
            yield return new Occurrence { Owner = p.Owner, Id = p.Id + ":" + (date?.ToString("yyyy-MM-dd") ?? "unscheduled"),
                PlanId = p.Id, Title = p.Title, Target = p.Target, Date = date, Week = week };
    }

    static async Task<Occurrence?> Resolve(SyncDb db, Guid owner, string id, CancellationToken ct)
    {
        var row = await db.Occurrences.FindAsync([owner, id], ct);
        if (row != null) return row;
        // 未来周的重复任务可能只在客户端生成。用原始日期还原，并校验它确实属于该模板。
        var parts = id.Split(':');
        if (parts.Length != 2 || !DateOnly.TryParseExact(parts[1], "yyyy-MM-dd", out var day)
            || day.Year is < 1900 or > 9900) return null;
        var plan = await db.Plans.FindAsync([owner, parts[0]], ct);
        if (plan == null || plan.RepeatDays == "") return null;
        row = Expand(plan, day.AddDays(-((int)day.DayOfWeek + 6) % 7)).SingleOrDefault(o => o.Id == id);
        if (row != null) db.Occurrences.Add(row);
        return row;
    }

    public static async Task<bool> Apply(SyncDb db, Guid owner, Change c, long version, CancellationToken ct)
    {
        Input x;
        try { x = c.Payload.Deserialize<Input>(JsonSerializerOptions.Web)!; }
        catch (JsonException) { return false; }
        var id = c.EntityId;
        if (id != id.Trim()) return false;
        switch (c.Entity)
        {
            case "plan":
                var days = x.RepeatDays ?? [];
                if (version != 1 || id.Length > 108 || id.Contains(':') || !ValidTitle(x.Title) ||
                    !Kinds.Contains(x.Kind) || x.Target is not > 0 || !InWeek(x) ||
                    days.Any(d => d < 1 || d > 7) || days.Distinct().Count() != days.Length ||
                    x.Time != null && !TimeOnly.TryParseExact(x.Time, "HH:mm", out _)) return false;
                var plan = new Plan { Owner = owner, Id = id, Title = x.Title!, Kind = x.Kind!, Book = x.Book ?? "",
                    Exercise = x.Exercise ?? "", Time = x.Time, Target = x.Target.Value,
                    Start = x.Date ?? x.Week!.Value, RepeatDays = string.Join(",", days) };
                db.Plans.Add(plan);
                db.Occurrences.AddRange(Expand(plan, x.Week!.Value, x.Date));
                break;
            case "occurrence":
            case "status":
            case "reschedule":
                var task = await Resolve(db, owner, id, ct);
                if (task == null) return false;
                if (c.Entity == "status")
                {
                    if (x.Status is not ("completed" or "pending" or "skipped")) return false;
                    task.Status = x.Status;
                }
                else if (c.Entity == "reschedule")
                {
                    if (!InWeek(x)) return false;
                    task.Date = x.Date;
                    task.Week = x.Week!.Value;
                }
                else
                {
                    if (!ValidTitle(x.Title) || x.Target is not > 0) return false;
                    task.Title = x.Title!;
                    task.Target = x.Target.Value;
                }
                task.Version = version;
                break;
            case "activity":
                if (!ValidTitle(x.Title) || !Kinds.Contains(x.Kind) || x.Minutes is not >= 0 ||
                    x.StartPage is < 0 || x.EndPage is < 0 || x.StartPage > x.EndPage ||
                    x.Distance is double distance && (!double.IsFinite(distance) || distance < 0) ||
                    x.OccurredAt is not { Year: >= 1900 and <= 9900 }) return false;
                if (x.OccurrenceId != null)
                {
                    var related = await Resolve(db, owner, x.OccurrenceId, ct);
                    if (related == null) return false;
                    if (x.Finish) related.Status = "completed";
                }
                var activity = await db.Activities.FindAsync([owner, id], ct);
                if (activity == null)
                {
                    activity = new() { Owner = owner, Id = id, OccurrenceId = x.OccurrenceId };
                    db.Activities.Add(activity);
                }
                if (activity.OccurrenceId != x.OccurrenceId) return false;
                activity.Kind = x.Kind!;
                activity.Title = x.Title!;
                activity.Minutes = x.Minutes.Value;
                activity.OccurredUtc = x.OccurredAt.Value.UtcDateTime;
                activity.StartPage = x.StartPage;
                activity.EndPage = x.EndPage;
                activity.Distance = x.Distance;
                activity.Note = x.Note ?? "";
                activity.Version = version;
                break;
            case "word":
                if (x.Word != null && x.Word != id || !ValidTitle(x.SentenceId)) return false;
                var word = await db.Words.FindAsync([owner, id], ct);
                if (word == null)
                {
                    word = new() { Owner = owner, Id = id, DueUtc = DateTime.UtcNow };
                    db.Words.Add(word);
                }
                word.Meaning = x.Meaning ?? word.Meaning;
                word.SentenceId = x.SentenceId!;
                word.Version = version;
                break;
            case "review":
                if (version != 1 || x.Rating is not (>= 0 and <= 3) || string.IsNullOrWhiteSpace(x.Word) ||
                    x.Scheduler is not (null or "afterword-interval-v1") ||
                    x.ReviewedAt is not { Year: >= 1900 and <= 9900 }) return false;
                var card = await db.Words.FindAsync([owner, x.Word], ct);
                if (card == null) return false;
                // 与移动端 afterword-interval-v1 对齐。评分 0 在十分钟后重试，其余按天排期。
                int old = card.IntervalDays;
                card.IntervalDays = Math.Min(3650, x.Rating switch
                    { 0 => 0, 1 => 1, 2 => old == 0 ? 3 : old * 2, _ => old == 0 ? 7 : old * 3 });
                var at = x.ReviewedAt.Value.UtcDateTime;
                card.DueUtc = x.Rating == 0 ? at.AddMinutes(10) : at.AddDays(card.IntervalDays);
                db.Reviews.Add(new() { Owner = owner, Id = id, WordId = card.Id, Rating = x.Rating.Value,
                    ReviewedUtc = at, NextDueUtc = card.DueUtc });
                break;
            case "progress":
                if (x.PositionMs is not >= 0 || x.FurthestMs < x.PositionMs) return false;
                var progress = await db.Progress.FindAsync([owner, id], ct);
                if (progress == null)
                {
                    progress = new() { Owner = owner, Id = id };
                    db.Progress.Add(progress);
                }
                progress.PositionMs = x.PositionMs.Value;
                progress.FurthestMs = Math.Max(progress.FurthestMs, x.FurthestMs ?? progress.PositionMs);
                progress.Version = version;
                break;
            default: return false;
        }
        return true;
    }
}
