using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace RedCast.Core;

/// <summary>The model list for the current connection («Обновить» in the header menu and in Settings).</summary>
public sealed class ModelDirectory : Observable
{
    public static ModelDirectory Shared { get; } = new();

    bool _busy;
    public bool Busy { get => _busy; private set => Set(ref _busy, value); }

    string _message = "";
    public string Message { get => _message; private set => Set(ref _message, value); }

    CancellationTokenSource? _cts;

    public async void Update(AppSettings s, bool force = false)
    {
        _cts?.Cancel();
        var cts = new CancellationTokenSource();
        _cts = cts;
        var backend = s.Backend;
        Message = "";
        Busy = false;
        if (!force && s.Choices.Count > 0) return;
        if (s.IsLogin)
        {
            if (new AccountClient(backend).Executable == null)
            {
                Message = "Сначала установите клиент и войдите в аккаунт.";
                return;
            }
        }
        else if (s.ActiveProvider is Provider provider)
        {
            if (provider.NeedsKey && s.ProviderKey.Length == 0) { Message = "Введите ключ и нажмите «Обновить»."; return; }
            if (!force && s.ProviderModel.Length == 0 && !provider.Local) { Message = "Нажмите «Обновить», чтобы загрузить список."; return; }
        }
        else return;
        var url = s.ProviderUrl;
        var key = s.ProviderKey;
        Busy = true;
        try
        {
            var rows = s.ActiveProvider is Provider p
                ? (await new OpenAICompatClient(p, key, url).ListModelsAsync(cts.Token))
                    .Select(id => new AvailableModel(id, id, new(), false, false)).ToList()
                : await Task.Run(() => new AccountClient(backend).ListModelsAsync(cts.Token));
            if (cts.IsCancellationRequested || backend != s.Backend || key != s.ProviderKey || url != s.ProviderUrl) return;
            s.SetChoices(backend, rows);
            if (rows.Count == 0) Message = "Нет доступных моделей. Проверьте подключение.";
            else if (s.ProviderModel.Length > 0 && rows.All(r => r.Id != s.ProviderModel))
                Message = "Сохранённая модель недоступна. Выберите другую.";
        }
        catch (Exception e)
        {
            if (!cts.IsCancellationRequested) Message = e.Message;
        }
        finally
        {
            if (_cts == cts) Busy = false;
        }
    }
}
