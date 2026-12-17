using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Shapes;
using RedCast.Core;
using WpfMath.Controls;
using WpfMath.Parsers;

namespace RedCast.UI;

/// <summary>
/// Answer text → WPF: Markdown (**bold**, `code`, headings, lists, tables, ``` code ```), LaTeX formulas
/// (\( \), \[ \], $ $, $$ $$, \begin{align}) and ```plot charts. Same rules as macos Resources/Math/answer.js.
/// The model's text is only ever shown, never executed.
/// </summary>
public static class Markdown
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.RegisterAttached(
        "Text", typeof(string), typeof(Markdown), new PropertyMetadata("", OnTextChanged));

    public static string GetText(DependencyObject d) => (string)d.GetValue(TextProperty);
    public static void SetText(DependencyObject d, string v) => d.SetValue(TextProperty, v);

    static readonly Brush CodeBg = Frozen(Color.FromRgb(0x0D, 0x10, 0x18));
    static readonly Brush InlineCodeBg = Frozen(Color.FromRgb(0x2B, 0x31, 0x40));
    static readonly Brush CodeLine = Frozen(Color.FromArgb(0x12, 0xFF, 0xFF, 0xFF));
    static readonly Brush CodeFg = Frozen(Color.FromRgb(0xB9, 0xDD, 0xFF));
    static readonly Brush TextFg = Frozen(Color.FromRgb(0xF2, 0xF2, 0xF4));
    static readonly Brush BulletFg = Frozen(Color.FromArgb(0xD9, 0xFF, 0x55, 0x63));
    static readonly Brush NumberFg = Frozen(Color.FromRgb(0x9A, 0x9F, 0xAB));
    static readonly Brush GridLine = Frozen(Color.FromRgb(0x36, 0x41, 0x54));
    static readonly Brush AxisLine = Frozen(Color.FromRgb(0x88, 0x95, 0xAB));
    static readonly Brush AxisText = Frozen(Color.FromRgb(0xB4, 0xBF, 0xD2));
    static readonly Brush TableHead = Frozen(Color.FromRgb(0x25, 0x2A, 0x35));
    static readonly Brush TableLine = Frozen(Color.FromRgb(0x38, 0x3F, 0x4C));
    static readonly Brush BadFormula = Frozen(Color.FromRgb(0xFF, 0xD3, 0x97));
    static readonly Color[] SeriesColors =
    {
        Color.FromRgb(0x83, 0xC4, 0xFF), Color.FromRgb(0xFF, 0x8D, 0x87), Color.FromRgb(0x6B, 0xDC, 0xB5),
        Color.FromRgb(0xE6, 0xBE, 0x70), Color.FromRgb(0xC3, 0xA6, 0xFF), Color.FromRgb(0x73, 0xE2, 0xEF),
    };
    static readonly FontFamily Mono = new("Cascadia Mono, Consolas");

    static Brush Frozen(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }

    static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not ContentControl host) return;
        host.Content = Build((e.NewValue as string) ?? "", AppSettings.Shared.FontSize);
    }

    // ```lang … ``` (an unfinished block while streaming), $$ … $$, \[ … \], \begin{env} … \end{env}
    static readonly Regex Blocks = new(
        @"```([^\n]*)\n([\s\S]*?)(?:```|$)|\$\$([\s\S]*?)\$\$|\\\[([\s\S]*?)\\\]|\\begin\{(equation\*?|align\*?|gather\*?)\}([\s\S]*?)\\end\{\5\}",
        RegexOptions.Compiled);

    public static UIElement Build(string text, double size)
    {
        var panel = new StackPanel();
        int end = 0;
        foreach (Match m in Blocks.Matches(text))
        {
            Prose(panel, text[end..m.Index], size);
            end = m.Index + m.Length;
            if (m.Groups[2].Success)
            {
                var lang = m.Groups[1].Value.Trim().ToLowerInvariant();
                var raw = m.Groups[2].Value.TrimEnd();
                if (lang == "plot")
                {
                    try { panel.Children.Add(Chart(raw, size)); }
                    catch { panel.Children.Add(CodeBlock(raw, size)); }
                }
                else if (lang is "math" or "latex" or "tex")
                    panel.Children.Add(DisplayFormula(Regex.Replace(raw.Trim(), @"^\$\$|\$\$$", ""), size));
                else
                    panel.Children.Add(CodeBlock(raw, size));
            }
            else
            {
                var src = m.Groups[5].Success ? m.Value : m.Groups[3].Success ? m.Groups[3].Value : m.Groups[4].Value;
                panel.Children.Add(DisplayFormula(src, size));
            }
        }
        Prose(panel, text[end..], size);
        return panel;
    }

    static readonly Regex Numbered = new(@"^\d{1,2}[.)]\s", RegexOptions.Compiled);
    static readonly Regex TableRule = new(@"^\|?\s*:?-{2,}.*\|", RegexOptions.Compiled);

    static void Prose(StackPanel panel, string str, double size)
    {
        if (str.Trim().Length == 0) return;
        var lines = str.Trim('\n', '\r').Split('\n').Select(l => l.TrimEnd('\r')).ToArray();
        TextBlock? block = null;
        for (int i = 0; i < lines.Length; i++)
        {
            var line = lines[i];
            var t = line.Trim();
            if (t.Contains('|') && i + 1 < lines.Length && TableRule.IsMatch(lines[i + 1]))
            {
                block = null;
                var rows = new List<string> { t };
                i++;
                while (i + 1 < lines.Length && lines[i + 1].Contains('|')) rows.Add(lines[++i].Trim());
                panel.Children.Add(Table(rows, size));
                continue;
            }
            if (block == null)
            {
                block = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = size, LineHeight = Math.Round(size * 1.45), Margin = new Thickness(0, 0, 0, 4) };
                panel.Children.Add(block);
            }
            else block.Inlines.Add(new LineBreak());
            bool heading = t.StartsWith('#');
            if (heading) t = t.TrimStart('#').Trim();
            else if (t.StartsWith("- ") || t.StartsWith("* ") || t.StartsWith("• "))
            {
                block.Inlines.Add(new Run("•  ") { Foreground = BulletFg, FontWeight = FontWeights.Bold });
                t = t[2..];
            }
            else if (Numbered.Match(t) is { Success: true } n)
            {
                block.Inlines.Add(new Run(n.Value) { Foreground = NumberFg, FontWeight = FontWeights.Medium });
                t = t[n.Length..];
            }
            else t = line;
            AddInline(block.Inlines, t, heading, size);
        }
    }

    // `code`, \( formula \), $formula$, **bold**, __bold__. «$5 и $10» is money, not a formula:
    // the $ pair must hug the formula (no space inside) and the closing $ must not precede a digit.
    static readonly Regex Token = new(@"`([^`]+)`|\\\((.+?)\\\)|(?<![\\\w$])\$(?=[^\s$])([^\n$]*?[^\s\\$])\$(?!\d)|\*\*([^*]+)\*\*|__([^_]+)__", RegexOptions.Compiled);

    static void AddInline(InlineCollection inlines, string text, bool bold, double size)
    {
        int at = 0;
        foreach (Match m in Token.Matches(text))
        {
            if (m.Index > at) inlines.Add(Plain(text[at..m.Index], bold));
            if (m.Groups[1].Success)
                inlines.Add(new Run(m.Groups[1].Value) { FontFamily = Mono, Background = InlineCodeBg, Foreground = CodeFg });
            else if (m.Groups[2].Success || m.Groups[3].Success)
            {
                var src = m.Groups[2].Success ? m.Groups[2].Value : m.Groups[3].Value;
                if (Formula(src, size, display: false) is UIElement f)
                    inlines.Add(new InlineUIContainer(f) { BaselineAlignment = BaselineAlignment.Center });
                else inlines.Add(new Run(src) { Foreground = BadFormula });
            }
            else
            {
                var span = new Span { FontWeight = FontWeights.SemiBold };
                AddInline(span.Inlines, m.Groups[4].Success ? m.Groups[4].Value : m.Groups[5].Value, true, size);
                inlines.Add(span);
            }
            at = m.Index + m.Length;
        }
        if (at < text.Length) inlines.Add(Plain(text[at..], bold));
    }

    static Run Plain(string s, bool bold) => new(s) { FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal };

    /// <summary>A rendered formula, or null when it does not parse (shown as text instead).</summary>
    static UIElement? Formula(string src, double size, bool display)
    {
        src = src.Trim();
        if (src.Length == 0 || src.Length > 6500) return null;
        try
        {
            WpfTeXFormulaParser.Instance.Parse(src);   // throws on errors: the control would show an error box
            return new FormulaControl
            {
                Formula = src,
                Scale = size * (display ? 1.2 : 1.1),
                Foreground = TextFg,
                SystemTextFontName = "Segoe UI",
                SnapsToDevicePixels = true,
            };
        }
        catch { return null; }
    }

    static UIElement DisplayFormula(string src, double size)
    {
        UIElement content = Formula(src, size, display: true)
                            ?? new TextBlock { Text = src.Trim(), Foreground = BadFormula, TextWrapping = TextWrapping.Wrap, FontFamily = Mono, FontSize = size - 2 };
        return new Border
        {
            Background = CodeBg, BorderBrush = CodeLine, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10),
            Padding = new Thickness(10, 12, 10, 12), Margin = new Thickness(0, 6, 0, 8),
            Child = new ScrollViewer
            {
                HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
                Content = new ContentControl { Content = content, HorizontalAlignment = HorizontalAlignment.Center },
            },
        };
    }

    static UIElement CodeBlock(string raw, double size)
    {
        var tb = new TextBox
        {
            Text = raw.Trim('\n', '\r'),
            IsReadOnly = true,
            FontFamily = Mono,
            FontSize = size - 2,
            Background = Brushes.Transparent,
            Foreground = CodeFg,
            CaretBrush = CodeFg,
            BorderThickness = new Thickness(0),
            TextWrapping = TextWrapping.NoWrap,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        };
        return new Border
        {
            Background = CodeBg, BorderBrush = CodeLine, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
            Padding = new Thickness(12), Margin = new Thickness(0, 8, 0, 8), Child = tb,
        };
    }

    static UIElement Table(List<string> rows, double size)
    {
        var grid = new Grid { Margin = new Thickness(0, 4, 0, 8) };
        var cells = rows.Select(r => r.Trim().Trim('|').Split('|').Select(c => c.Trim()).ToArray()).ToList();
        int cols = cells.Max(c => c.Length);
        for (int c = 0; c < cols; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        for (int r = 0; r < cells.Count; r++)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            for (int c = 0; c < cols; c++)
            {
                var tb = new TextBlock { TextWrapping = TextWrapping.Wrap, FontSize = size - 1, MaxWidth = 360 };
                AddInline(tb.Inlines, c < cells[r].Length ? cells[r][c] : "", r == 0, size - 1);
                var cell = new Border
                {
                    BorderBrush = TableLine, BorderThickness = new Thickness(c == 0 ? 1 : 0, r == 0 ? 1 : 0, 1, 1),
                    Background = r == 0 ? TableHead : Brushes.Transparent, Padding = new Thickness(8, 5, 8, 5), Child = tb,
                };
                Grid.SetRow(cell, r);
                Grid.SetColumn(cell, c);
                grid.Children.Add(cell);
            }
        }
        return new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = grid,
        };
    }

    /// <summary>```plot {"title","x","y","series":[{"name","points":[[x,y],…]}]} → a line chart.</summary>
    static UIElement Chart(string json, double size)
    {
        var spec = JsonNode.Parse(json) as JsonObject ?? throw new FormatException();
        var series = spec["series"] as JsonArray ?? throw new FormatException();
        if (series.Count == 0 || series.Count > 6) throw new FormatException();
        var sets = series.Select(s => (
            Name: s?["name"]?.ToString() ?? "",
            Points: (s?["points"] as JsonArray ?? throw new FormatException())
                .Select(p => p is JsonArray a && a.Count == 2 ? (X: a[0]!.GetValue<double>(), Y: a[1]!.GetValue<double>()) : throw new FormatException())
                .ToList())).ToList();
        var all = sets.SelectMany(s => s.Points).ToList();
        if (all.Count > 1500 || sets.Any(s => s.Points.Count == 0) ||
            all.Any(p => !double.IsFinite(p.X) || !double.IsFinite(p.Y) || Math.Abs(p.X) >= 1e100 || Math.Abs(p.Y) >= 1e100))
            throw new FormatException();
        (double, double) Range(Func<(double X, double Y), double> f)
        {
            double a = all.Min(f), b = all.Max(f);
            double d = (b - a != 0 ? b - a : Math.Abs(a) > 0 ? Math.Abs(a) : 1) * (a == b ? 0.5 : 0.06);
            return (a - d, b + d);
        }
        var (x0, x1) = Range(p => p.X);
        var (y0, y1) = Range(p => p.Y);
        const double W = 440, H = 255;
        double X(double x) => 66 + 350 * (x - x0) / (x1 - x0);
        double Y(double y) => 207 - 180 * (y - y0) / (y1 - y0);
        string Fmt(double n) => double.Parse(n.ToString("G3", CultureInfo.InvariantCulture), CultureInfo.InvariantCulture).ToString(CultureInfo.InvariantCulture);
        var canvas = new Canvas { Width = W, Height = H };
        void Line(double a, double b, double c, double d, Brush brush) =>
            canvas.Children.Add(new Line { X1 = a, Y1 = b, X2 = c, Y2 = d, Stroke = brush, StrokeThickness = 1 });
        void Label(string s, double x, double y, TextAlignment align)
        {
            var tb = new TextBlock { Text = s, FontSize = 11, Foreground = AxisText, Width = 120, TextAlignment = align };
            Canvas.SetLeft(tb, align == TextAlignment.Center ? x - 60 : align == TextAlignment.Right ? x - 120 : x);
            Canvas.SetTop(tb, y - 13);
            canvas.Children.Add(tb);
        }
        for (int i = 0; i <= 4; i++)
        {
            double x = x0 + i * (x1 - x0) / 4, y = y0 + i * (y1 - y0) / 4;
            Line(X(x), 27, X(x), 207, GridLine);
            Line(66, Y(y), 416, Y(y), GridLine);
            Label(Fmt(x), X(x), 225, TextAlignment.Center);
            Label(Fmt(y), 60, Y(y) + 4, TextAlignment.Right);
        }
        if (x0 <= 0 && x1 >= 0) Line(X(0), 27, X(0), 207, AxisLine);
        if (y0 <= 0 && y1 >= 0) Line(66, Y(0), 416, Y(0), AxisLine);
        Label(Cut(spec["y"]?.ToString() ?? "y", 42), 66, 16, TextAlignment.Left);
        Label(Cut(spec["x"]?.ToString() ?? "x", 42), 240, 247, TextAlignment.Center);
        var legend = new WrapPanel { Margin = new Thickness(0, 4, 0, 0) };
        for (int i = 0; i < sets.Count; i++)
        {
            var brush = Frozen(SeriesColors[i]);
            var poly = new Polyline { Stroke = brush, StrokeThickness = 2.4, StrokeLineJoin = PenLineJoin.Round };
            foreach (var (px, py) in sets[i].Points) poly.Points.Add(new Point(X(px), Y(py)));
            canvas.Children.Add(poly);
            if (sets[i].Points.Count <= 30)
                foreach (var (px, py) in sets[i].Points)
                {
                    var dot = new Ellipse { Width = 6, Height = 6, Fill = brush, ToolTip = $"{px.ToString(CultureInfo.InvariantCulture)}, {py.ToString(CultureInfo.InvariantCulture)}" };
                    Canvas.SetLeft(dot, X(px) - 3);
                    Canvas.SetTop(dot, Y(py) - 3);
                    canvas.Children.Add(dot);
                }
            legend.Children.Add(new TextBlock { Text = sets[i].Name.Length > 0 ? sets[i].Name : (i + 1).ToString(), Foreground = brush, FontSize = size - 2, Margin = new Thickness(0, 0, 12, 0) });
        }
        var body = new StackPanel();
        body.Children.Add(new TextBlock { Text = Cut(spec["title"]?.ToString() ?? "График", 90), FontWeight = FontWeights.SemiBold, FontSize = size - 1, Margin = new Thickness(0, 0, 0, 5) });
        body.Children.Add(new Viewbox { Child = canvas, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly, HorizontalAlignment = HorizontalAlignment.Left });
        body.Children.Add(legend);
        return new Border
        {
            Background = CodeBg, BorderBrush = CodeLine, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10),
            Padding = new Thickness(10), Margin = new Thickness(0, 6, 0, 8), Child = body,
        };
    }

    static string Cut(string s, int n) => s.Length > n ? s[..n] : s;
}
