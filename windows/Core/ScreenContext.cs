using System;
using System.Collections.ObjectModel;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;
using Screen = System.Windows.Forms.Screen;

namespace RedCast.Core;

/// <summary>One frame of a display: JPEG for the model and, unless it is a fast snapshot, the OCR text.</summary>
public sealed record ScreenFrame(byte[] Jpeg, string Text, DateTime Time, string Display)
{
    public string TimeLabel => Time.ToString("HH:mm:ss");
    /// <summary>Small grey thumbnail: an equal one means the screen did not change (no new JPEG or OCR).</summary>
    public byte[] Signature { get; init; } = Array.Empty<byte>();
}

/// <summary>
/// «Экран»: a snapshot for one question, or watching a chosen display (a frame every ~3 s, the last 6 kept
/// in memory) so every typed question carries a fresh frame. Nothing is written to disk.
/// </summary>
public sealed class ScreenContext : Observable
{
    public ObservableCollection<ScreenFrame> Frames { get; } = new();
    public Action? OnStop;
    public Action<Exception>? OnError;

    bool _active;
    public bool Active { get => _active; private set => Set(ref _active, value); }

    string _name = "";
    public string Name { get => _name; private set => Set(ref _name, value); }

    CancellationTokenSource? _watch;
    string? _device;
    Guid _generation = Guid.NewGuid();

    public static Screen[] Displays => Screen.AllScreens;

    public static string Title(Screen s, int index) =>
        $"Экран {index + 1}{(s.Primary ? " · основной" : "")} · {s.Bounds.Width}×{s.Bounds.Height}";

    public void Start(Screen screen)
    {
        Stop();
        _device = screen.DeviceName;
        int index = Array.FindIndex(Displays, s => s.DeviceName == screen.DeviceName);
        Name = Title(screen, Math.Max(0, index));
        Active = true;
        var cts = new CancellationTokenSource();
        _watch = cts;
        var token = _generation;
        var ui = Application.Current.Dispatcher;
        _ = Task.Run(async () =>
        {
            while (!cts.IsCancellationRequested)
            {
                try
                {
                    var previous = await ui.InvokeAsync(() => Frames.LastOrDefault()?.Signature);
                    var frame = await CaptureAsync(screen.DeviceName, fastImage: false, unless: previous);
                    await ui.InvokeAsync(() =>
                    {
                        if (_generation != token || frame == null) return;
                        var last = Frames.LastOrDefault();
                        if (last == null || last.Text != frame.Text || !last.Jpeg.AsSpan().SequenceEqual(frame.Jpeg))
                        {
                            Frames.Add(frame);
                            while (Frames.Count > 6) Frames.RemoveAt(0);
                        }
                    });
                    await Task.Delay(TimeSpan.FromSeconds(3), cts.Token);
                }
                catch (OperationCanceledException) { return; }
                catch (Exception e)
                {
                    await ui.InvokeAsync(() =>
                    {
                        if (_generation != token) return;
                        Stop();
                        OnError?.Invoke(e);
                    });
                    return;
                }
            }
        });
    }

    public void Stop()
    {
        _generation = Guid.NewGuid();
        _watch?.Cancel();
        _watch = null;
        Frames.Clear();
        OnStop?.Invoke();
        Active = false;
        _device = null;
        Name = "";
    }

    /// <summary>The frame to send with a question: a chosen one, the previous one or a fresh capture.</summary>
    public async Task<ScreenFrame> SnapshotAsync(bool previous, DateTime? selected, bool fastImage)
    {
        if (selected is DateTime when)
            return Frames.FirstOrDefault(f => f.Time == when) ?? throw new LLMException("Кадр уже вышел из буфера. Выберите другой.");
        if (previous)
        {
            if (Frames.Count < 2) throw new LLMException("Ещё нет предыдущего кадра.");
            return Frames[^2];
        }
        var token = _generation;
        var device = _device ?? Screen.FromPoint(System.Windows.Forms.Cursor.Position).DeviceName;
        var frame = await Task.Run(() => CaptureAsync(device, fastImage)) ?? throw new LLMException("Экран недоступен.");
        if (token != _generation) throw new OperationCanceledException();
        return frame;
    }

    static byte[] Signature(Bitmap bmp)
    {
        const int w = 160, h = 90;
        using var small = new Bitmap(w, h, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(small))
        {
            g.InterpolationMode = InterpolationMode.Bilinear;
            g.DrawImage(bmp, 0, 0, w, h);
        }
        var data = small.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        try
        {
            var raw = new byte[data.Stride * h];
            System.Runtime.InteropServices.Marshal.Copy(data.Scan0, raw, 0, raw.Length);
            var sig = new byte[w * h];
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                {
                    int i = y * data.Stride + x * 3;
                    sig[y * w + x] = (byte)((raw[i] * 29 + raw[i + 1] * 150 + raw[i + 2] * 77) >> 8);
                }
            return sig;
        }
        finally { small.UnlockBits(data); }
    }

    /// <summary>null when the screen still matches «unless» (the last kept frame's signature).</summary>
    static async Task<ScreenFrame?> CaptureAsync(string device, bool fastImage, byte[]? unless = null)
    {
        var screen = Displays.FirstOrDefault(s => s.DeviceName == device)
                     ?? throw new LLMException("Дисплей отключён. Выберите другой экран.");
        var b = screen.Bounds;
        using var full = new Bitmap(b.Width, b.Height, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(full))
            g.CopyFromScreen(b.Left, b.Top, 0, 0, b.Size, CopyPixelOperation.SourceCopy);
        var signature = Signature(full);
        if (unless != null && unless.Length > 0 && unless.AsSpan().SequenceEqual(signature)) return null;

        double scale = Math.Min(2.0, (fastImage ? 1920.0 : 2400.0) / Math.Max(b.Width, b.Height));
        int w = Math.Max(1, (int)(b.Width * scale)), h = Math.Max(1, (int)(b.Height * scale));
        using var scaled = new Bitmap(w, h, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(scaled))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.DrawImage(full, 0, 0, w, h);
        }
        var jpeg = Encode(scaled, fastImage ? 84L : 91L);
        if (fastImage) return new ScreenFrame(jpeg, "", DateTime.Now, device) { Signature = signature };
        string text = "";
        try { text = await RecognizeAsync(scaled); } catch { }
        return new ScreenFrame(jpeg, text.Length > 10000 ? text[..10000] : text, DateTime.Now, device) { Signature = signature };
    }

    static byte[] Encode(Bitmap bmp, long quality)
    {
        var codec = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
        using var ep = new EncoderParameters(1);
        ep.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, quality);
        using var ms = new MemoryStream();
        bmp.Save(ms, codec, ep);
        return ms.ToArray();
    }

    static OcrEngine? _ocr;

    /// <summary>Windows OCR in the user's languages (Russian / Ukrainian need the language added in Windows settings).</summary>
    static async Task<string> RecognizeAsync(Bitmap bmp)
    {
        var engine = _ocr ??= OcrEngine.TryCreateFromUserProfileLanguages()
                              ?? OcrEngine.TryCreateFromLanguage(new Windows.Globalization.Language("en-US"));
        if (engine == null) return "";
        Bitmap source = bmp;
        Bitmap? smaller = null;
        uint max = OcrEngine.MaxImageDimension;
        if (bmp.Width > max || bmp.Height > max)
        {
            double k = (double)max / Math.Max(bmp.Width, bmp.Height);
            smaller = new Bitmap(bmp, Math.Max(1, (int)(bmp.Width * k)), Math.Max(1, (int)(bmp.Height * k)));
            source = smaller;
        }
        try
        {
            using var ms = new MemoryStream();
            source.Save(ms, ImageFormat.Bmp);
            using var stream = new InMemoryRandomAccessStream();
            await stream.WriteAsync(ms.ToArray().AsBuffer());
            stream.Seek(0);
            var decoder = await BitmapDecoder.CreateAsync(stream);
            using var soft = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
            var result = await engine.RecognizeAsync(soft);
            return string.Join("\n", result.Lines.Select(l => l.Text));
        }
        finally { smaller?.Dispose(); }
    }
}
