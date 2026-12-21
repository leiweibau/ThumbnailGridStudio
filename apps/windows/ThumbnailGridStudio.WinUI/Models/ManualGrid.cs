namespace ThumbnailGridStudio.WinUI.Models;

public sealed record ManualGrid(int Columns, int Rows, IReadOnlyList<TimeSpan> Positions);

internal static class FrameTimestamp
{
    // Keep full precision in the draft. Only round at display and file naming time.
    public static string Format(TimeSpan position, bool fileName = false)
    {
        var time = TimeSpan.FromMilliseconds(Math.Max(0, Math.Round(position.TotalMilliseconds)));
        var text = FormattableString.Invariant(
            $"{(int)time.TotalHours:00}:{time.Minutes:00}:{time.Seconds:00}.{time.Milliseconds:000}");
        return fileName ? text.Replace(':', '-').Replace('.', '_') : text;
    }
}

public sealed class ManualGridDraft
{
    private readonly int _initialColumns;
    private readonly int _initialRows;
    private readonly TimeSpan?[] _initial;
    private readonly List<TimeSpan?> _slots;
    private bool _replace;

    public ManualGridDraft(int columns, int rows, ManualGrid? applied = null)
    {
        Columns = _initialColumns = applied?.Columns ?? Math.Clamp(columns, 1, 10);
        Rows = _initialRows = applied?.Rows ?? Math.Clamp(rows, 1, 10);
        _initial = applied?.Positions.Select(p => (TimeSpan?)p).ToArray() ?? new TimeSpan?[Columns * Rows];
        _slots = new(_initial);
        Positions = _slots.AsReadOnly();
    }

    public int Columns { get; private set; }
    public int Rows { get; private set; }
    public IReadOnlyList<TimeSpan?> Positions { get; }
    public int SelectedIndex { get; private set; }
    public bool IsDirty => Columns != _initialColumns || Rows != _initialRows || !_slots.SequenceEqual(_initial);
    public bool HasFrames => _slots.Any(slot => slot.HasValue);
    public bool IsComplete => !_slots.Contains(null);
    public bool CanCapture => !IsComplete || _replace;

    public void Select(int index)
    {
        _replace = _slots[index].HasValue;
        SelectedIndex = index;
    }

    public void Clear(int index)
    {
        _slots[index] = null;
        Select(index);
    }

    public void ClearAll()
    {
        for (var i = 0; i < _slots.Count; i++) _slots[i] = null;
        Select(0);
    }

    public bool Capture(TimeSpan position)
    {
        if (!CanCapture || position < TimeSpan.Zero) return false;
        _slots[SelectedIndex] = position;
        _replace = false;
        var next = _slots.IndexOf(null, SelectedIndex + 1);
        if (next < 0) next = _slots.IndexOf(null);
        if (next >= 0) SelectedIndex = next;
        return true;
    }

    public bool TryResize(int columns, int rows)
    {
        if (columns is < 1 or > 10 || rows is < 1 or > 10) return false;
        var count = columns * rows;
        if (_slots.Skip(count).Any(p => p.HasValue)) return false;
        if (count < _slots.Count) _slots.RemoveRange(count, _slots.Count - count);
        while (_slots.Count < count) _slots.Add(null);
        Columns = columns;
        Rows = rows;
        SelectedIndex = Math.Min(SelectedIndex, count - 1);
        if (!_replace && _slots[SelectedIndex].HasValue && !IsComplete) SelectedIndex = _slots.IndexOf(null);
        return true;
    }

    public bool CanAutofill(TimeSpan duration) => !IsComplete && duration > (_slots.Max() ?? TimeSpan.Zero);

    public bool Autofill(TimeSpan duration)
    {
        if (!CanAutofill(duration)) return false;
        var highest = _slots.Max();
        var gaps = _slots.Count(p => p is null);
        var filled = 0;
        for (var i = 0; i < _slots.Count; i++)
        {
            if (_slots[i].HasValue) continue;
            var ticks = highest is { } start
                ? start.Ticks + (duration.Ticks - start.Ticks) * (filled + 1m) / (gaps + 1)
                : duration.Ticks * (gaps == 1 ? .5m : .05m + .9m * filled / (gaps - 1));
            _slots[i] = TimeSpan.FromTicks((long)ticks);
            filled++;
        }
        _replace = false;
        return true;
    }

    public ManualGrid? Build() => IsComplete
        ? new ManualGrid(Columns, Rows, _slots.ConvertAll(p => p!.Value).AsReadOnly())
        : null;
}
