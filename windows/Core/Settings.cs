using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows.Threading;

namespace RedCast.Core;

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected bool Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value;
        OnChanged(name);
        return true;
    }

    protected void OnChanged([CallerMemberName] string? name = null)
        => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}

public record Option(string Id, string Title)
{
    public override string ToString() => Title;
}

public static class Catalog
{
    public static readonly Option[] Backends = new[]
    {
        new Option("chatgpt", "ChatGPT · вход через Codex"),
        new Option("googleai", "Gemini · вход через Google Antigravity"),
        new Option("veniceweb", "Venice · веб-чат без ключа (вручную)"),
        new Option("api", "Claude — Anthropic API, ключ (самый быстрый)"),
        new Option("claudecode", "Claude — подписка Pro/Max через Claude Code"),
    }.Concat(Providers.All.Select(p => new Option(p.Id, p.Title))).ToArray();

    public static readonly Option[] Models =
    {
        new("claude-opus-5-5", "Opus 5.5 — самый умный · ответ через ~2 с"),
        new("claude-sonnet-5-5", "Sonnet 5.5 — быстрый и умный · ~1 с"),
        new("claude-haiku-5-5", "Haiku 5.5 — самый быстрый · ~1 с"),
    };

    public static readonly Option[] Efforts =
    {
        new("low", "Быстро"),
        new("medium", "Глубже"),
        new("high", "Максимум"),
    };

    public static readonly Option[] SpeechLanguages =
    {
        new("auto", "Авто · RU / UA / EN"),
        new("ru", "Русский"),
        new("uk", "Українська"),
        new("en", "English"),
    };

    /// <summary>Length of the next answer (chosen above the chat).</summary>
    public static readonly Option[] Depths =
    {
        new("brief", "Кратко"),
        new("adaptive", "Авто"),
        new("detailed", "Подробно"),
    };

    public static string BackendShort(string backend) => backend switch
    {
        "chatgpt" => "ChatGPT",
        "googleai" => "Gemini",
        "veniceweb" => "Venice",
        "api" => "Claude API",
        "claudecode" => "Claude · подписка",
        _ => Providers.Find(backend)?.Title.Split(" — ")[0] ?? backend,
    };

    public static readonly Option[] AnswerLanguages =
    {
        new("same", "На языке вопроса"),
        new("ru", "Русский"),
        new("uk", "Українська"),
        new("en", "English"),
    };

    public static readonly Option[] WhisperModels =
    {
        new("large-v3-turbo-q5_0", "Large v3 Turbo сжатая · 0,6 ГБ (рекомендуется)"),
        new("large-v3-turbo", "Large v3 Turbo · 1,6 ГБ (нужна видеокарта)"),
        new("small", "Small · 0,5 ГБ (для слабых ПК, точность ниже)"),
    };
}

public sealed class AppSettings : Observable
{
    public static AppSettings Shared { get; } = Load();

    static string Dir => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "RedCast");
    static string FilePath => Path.Combine(Dir, "settings.json");

    readonly DispatcherTimer _saveTimer;

    public AppSettings()
    {
        _saveTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(600) };
        _saveTimer.Tick += (_, _) => { _saveTimer.Stop(); Save(); };
        PropertyChanged += (_, _) => { _saveTimer.Stop(); _saveTimer.Start(); };
    }

    // Claude
    string _backend = "api";
    public string Backend
    {
        get => _backend;
        set
        {
            if (!Set(ref _backend, value)) return;
            OnChanged(nameof(ActiveProvider));
            OnChanged(nameof(ProviderKey));
            OnChanged(nameof(ProviderModel));
            OnChanged(nameof(ProviderUrl));
            OnChanged(nameof(IsLogin));
        }
    }

    /// <summary>ChatGPT via Codex or Gemini via Antigravity: the provider's own CLI holds the login.</summary>
    [JsonIgnore]
    public bool IsLogin => Backend is "chatgpt" or "googleai";

    /// <summary>Models listed by the CLI or the provider («Обновить»), per backend. Not saved.</summary>
    [JsonIgnore]
    public Dictionary<string, List<AvailableModel>> LoginModels { get; } = new();

    [JsonIgnore]
    public List<AvailableModel> Choices => LoginModels.TryGetValue(Backend, out var v) ? v : new();

    [JsonIgnore]
    public AvailableModel? Choice => Choices.FirstOrDefault(m => ProviderModel.Length == 0 ? m.Primary : m.Id == ProviderModel);

    public void SetChoices(string backend, List<AvailableModel> rows)
    {
        LoginModels[backend] = rows;
        OnChanged(nameof(Choices));
    }

    /// <summary>The model name for the header and the answer cards.</summary>
    [JsonIgnore]
    public string ModelTitle
    {
        get
        {
            if (IsLogin) return Choice?.Title ?? (ProviderModel.Length == 0 ? "по умолчанию" : ProviderModel);
            if (Backend is "api" or "claudecode")
                return Catalog.Models.FirstOrDefault(o => o.Id == Model)?.Title.Split(" —")[0] ?? Model;
            return ActiveModel;
        }
    }

    [JsonIgnore]
    public string EffortTitle => Catalog.Efforts.FirstOrDefault(o => o.Id == Effort)?.Title ?? "Быстро";

    /// <summary>The model's own reasoning level for the chosen depth (ChatGPT lists them per model).</summary>
    [JsonIgnore]
    public string EffectiveEffort => Choice?.Effective(Effort) ?? Effort;

    string _depth = "adaptive";
    public string Depth { get => _depth; set => Set(ref _depth, value); }

    [JsonIgnore]
    public string DepthTitle => Catalog.Depths.FirstOrDefault(o => o.Id == Depth)?.Title ?? "Авто";

    // Other providers (OpenAI-compatible): key, model and server address per provider.
    public Dictionary<string, string> ProviderKeys { get; set; } = new();     // DPAPI-protected
    public Dictionary<string, string> ProviderModels { get; set; } = new();
    public Dictionary<string, string> ProviderUrls { get; set; } = new();

    [JsonIgnore]
    public Provider? ActiveProvider => Providers.Find(Backend);

    [JsonIgnore]
    public string ProviderKey
    {
        get => ProviderKeys.TryGetValue(Backend, out var v) ? Unprotect(v) : "";
        set
        {
            if (value.Trim() == ProviderKey) return;
            ProviderKeys[Backend] = Protect(value.Trim());
            LoginModels.Remove(Backend);
            OnChanged();
        }
    }

    [JsonIgnore]
    public string ProviderModel
    {
        get => ProviderModels.TryGetValue(Backend, out var v) ? v : "";
        set
        {
            if (value.Trim() == ProviderModel) return;
            ProviderModels[Backend] = value.Trim();
            OnChanged();
        }
    }

    [JsonIgnore]
    public string ProviderUrl
    {
        get => ProviderUrls.TryGetValue(Backend, out var v) && v.Length > 0 ? v : ActiveProvider?.BaseUrl ?? "";
        set
        {
            if (value.Trim() == ProviderUrl) return;
            ProviderUrls[Backend] = value.Trim();
            LoginModels.Remove(Backend);
            OnChanged();
        }
    }

    /// <summary>The model for the current connection: a Claude model or the provider's model id.</summary>
    [JsonIgnore]
    public string ActiveModel => IsLogin ? ProviderModel : Backend == "veniceweb" ? "Веб-чат" : ActiveProvider != null ? ProviderModel : Model;

    string _apiKeyProtected = "";
    public string ApiKeyProtected { get => _apiKeyProtected; set => Set(ref _apiKeyProtected, value); }

    [JsonIgnore]
    public string ApiKey
    {
        get => Unprotect(ApiKeyProtected);
        set { ApiKeyProtected = Protect(value.Trim()); OnChanged(); }
    }

    string _model = "claude-opus-5-5";
    public string Model { get => _model; set => Set(ref _model, value); }

    string _effort = "low";
    public string Effort { get => _effort; set => Set(ref _effort, value); }

    bool _fastMode;
    public bool FastMode { get => _fastMode; set => Set(ref _fastMode, value); }

    string _claudePath = "";
    public string ClaudePath { get => _claudePath; set => Set(ref _claudePath, value); }

    // Speech
    string _speechLanguage = "auto";
    public string SpeechLanguage { get => _speechLanguage; set => Set(ref _speechLanguage, value); }

    string _whisperModel = "large-v3-turbo-q5_0";
    public string WhisperModel { get => _whisperModel; set => Set(ref _whisperModel, value); }

    bool _preciseTerms;
    /// <summary>Give Whisper the terms as a prompt: exact spelling of terms, a bit slower per phrase.</summary>
    public bool PreciseTerms { get => _preciseTerms; set => Set(ref _preciseTerms, value); }

    /// <summary>2.7: «auto» picks only between ru / uk / en and keeps one language per phrase → made the default once.</summary>
    public bool SpeechLanguageAuto27 { get; set; }

    bool _useGpu = true;
    public bool UseGpu { get => _useGpu; set => Set(ref _useGpu, value); }

    string _vocabulary = "Python, C++, C#, TCP/IP, DNS, HTTPS, SQL, Linux, Git, Docker, RSA, AES, SHA-256, TLS, API.";
    public string Vocabulary { get => _vocabulary; set => Set(ref _vocabulary, value); }

    double _silenceMs = 550;
    public double SilenceMs { get => _silenceMs; set => Set(ref _silenceMs, value); }

    bool _captureMic = true;
    public bool CaptureMic { get => _captureMic; set => Set(ref _captureMic, value); }

    string _micDeviceId = "";
    /// <summary>WASAPI endpoint id of the chosen microphone; "" = Windows default.</summary>
    public string MicDeviceId { get => _micDeviceId; set => Set(ref _micDeviceId, value); }

    bool _autoAnswer = true;
    public bool AutoAnswer { get => _autoAnswer; set => Set(ref _autoAnswer, value); }

    string _listenMode = "auto";
    public string ListenMode { get => _listenMode; set { if (Set(ref _listenMode, value)) OnChanged(nameof(IsManual)); } }

    [JsonIgnore]
    public bool IsManual => ListenMode == "manual";

    // Profile
    string _answerLanguage = "same";
    public string AnswerLanguage { get => _answerLanguage; set => Set(ref _answerLanguage, value); }

    string _resume = "";
    public string Resume { get => _resume; set => Set(ref _resume, value); }

    string _jobDescription = "";
    public string JobDescription { get => _jobDescription; set => Set(ref _jobDescription, value); }

    string _answerFormat = "";
    /// <summary>How Claude must format every answer; "" = built-in format.</summary>
    public string AnswerFormat { get => _answerFormat; set => Set(ref _answerFormat, value); }

    string _extraInstructions = "";
    public string ExtraInstructions { get => _extraInstructions; set => Set(ref _extraInstructions, value); }

    // Window
    double _opacity = 0.95;
    public double Opacity { get => _opacity; set => Set(ref _opacity, value); }

    double _fontSize = 15;
    public double FontSize { get => _fontSize; set => Set(ref _fontSize, value); }

    bool _hideFromCapture = true;
    public bool HideFromCapture { get => _hideFromCapture; set => Set(ref _hideFromCapture, value); }

    double _left = double.NaN, _top = double.NaN, _width = 560, _height = 720;
    public double WindowLeft { get => _left; set => Set(ref _left, value); }
    public double WindowTop { get => _top; set => Set(ref _top, value); }
    public double WindowWidth { get => _width; set => Set(ref _width, value); }
    public double WindowHeight { get => _height; set => Set(ref _height, value); }

    // Hotkeys: action id → "mods|vk|label" ("" = disabled). Missing = default.
    public Dictionary<string, string> HotKeys { get; set; } = new();

    public void TouchHotKeys() => OnChanged(nameof(HotKeys));

    // MARK: persistence

    static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        NumberHandling = JsonNumberHandling.AllowNamedFloatingPointLiterals,
    };

    static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var s = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath), JsonOptions);
                if (s != null)
                {
                    if (!s.SpeechLanguageAuto27)
                    {
                        s.SpeechLanguageAuto27 = true;
                        s.SpeechLanguage = "auto";
                    }
                    return s;
                }
            }
        }
        catch
        {
            // Broken file → defaults, but keep a copy instead of overwriting it with the next Save().
            try { File.Copy(FilePath, FilePath + ".broken", overwrite: true); } catch { }
        }
        // New install: ChatGPT through Codex only if Codex is installed, otherwise the Claude API as before.
        return new AppSettings
        {
            SpeechLanguageAuto27 = true,
            Backend = new AccountClient("chatgpt").Executable != null ? "chatgpt" : "api",
        };
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Dir);
            // Write a temp file and swap it in: a crash or power loss mid-write can't leave
            // a half-written settings.json (API key, resume, hotkeys would be lost).
            var tmp = FilePath + ".tmp";
            using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None))
            using (var w = new StreamWriter(fs, new UTF8Encoding(false)))
            {
                w.Write(JsonSerializer.Serialize(this, JsonOptions));
                w.Flush();
                fs.Flush(flushToDisk: true);
            }
            if (File.Exists(FilePath)) File.Replace(tmp, FilePath, null);
            else File.Move(tmp, FilePath);
        }
        catch { }
    }

    static string Protect(string plain)
    {
        if (string.IsNullOrEmpty(plain)) return "";
        var bytes = ProtectedData.Protect(Encoding.UTF8.GetBytes(plain), null, DataProtectionScope.CurrentUser);
        return Convert.ToBase64String(bytes);
    }

    static string Unprotect(string b64)
    {
        if (string.IsNullOrEmpty(b64)) return "";
        try
        {
            var bytes = ProtectedData.Unprotect(Convert.FromBase64String(b64), null, DataProtectionScope.CurrentUser);
            return Encoding.UTF8.GetString(bytes);
        }
        catch { return ""; }
    }

    public string AnswerLanguageInstruction => AnswerLanguage switch
    {
        "ru" => "Всегда отвечай на русском языке.",
        "uk" => "Завжди відповідай українською мовою.",
        "en" => "Always answer in English.",
        _ => "Отвечай на том же языке, на котором задан вопрос (русский → русский, украинский → украинский, английский → английский).",
    };

    public string? WhisperLanguage => SpeechLanguage == "auto" ? null : SpeechLanguage;
}
