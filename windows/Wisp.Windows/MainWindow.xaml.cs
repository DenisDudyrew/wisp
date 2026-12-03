using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace Wisp.Windows;

public sealed class Node
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Protocol { get; set; } = "";
    public string Server { get; set; } = "";
    public ushort Port { get; set; }
    [JsonPropertyName("raw_uri")]
    public string RawUri { get; set; } = "";
    public string DisplayName => $"{Name}    {Protocol} · {Server}:{Port}";
}

public partial class MainWindow : Window
{
    private sealed class ImportReport
    {
        public List<Node> Nodes { get; set; } = [];
        public SkippedProfiles Skipped { get; set; } = new();
    }

    private sealed class SkippedProfiles
    {
        [JsonPropertyName("unsupported_transport")]
        public int UnsupportedTransport { get; set; }
        [JsonPropertyName("unsupported_transport_lines")]
        public int[] UnsupportedTransportLines { get; set; } = [];
        [JsonPropertyName("unsupported_scheme")]
        public int UnsupportedScheme { get; set; }
        [JsonPropertyName("unsupported_scheme_lines")]
        public int[] UnsupportedSchemeLines { get; set; } = [];
        public int Invalid { get; set; }
        [JsonPropertyName("invalid_lines")]
        public int[] InvalidLines { get; set; } = [];

        public string? Warning()
        {
            var reasons = new List<string>();
            void Add(string reason, int count, int[] lines)
            {
                if (count == 0) return;
                var suffix = count > lines.Length ? ", …" : "";
                reasons.Add($"{reason} — {count} (строки {string.Join(", ", lines)}{suffix})");
            }
            Add("неподдерживаемый транспорт", UnsupportedTransport, UnsupportedTransportLines);
            Add("неподдерживаемый формат ссылки", UnsupportedScheme, UnsupportedSchemeLines);
            Add("некорректная конфигурация", Invalid, InvalidLines);
            return reasons.Count == 0 ? null : "Пропущенные точки: " + string.Join(", ", reasons);
        }
    }

    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(25) };
    private static readonly JsonSerializerOptions JsonOptions = new() { PropertyNameCaseInsensitive = true };
    private readonly ObservableCollection<Node> _nodes = [];
    private readonly string _dataPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Wisp", "profiles.dat");
    private Process? _tunnel;
    private readonly DispatcherTimer _processTimer = new() { Interval = TimeSpan.FromSeconds(1) };

    public MainWindow()
    {
        InitializeComponent();
        NodesList.ItemsSource = _nodes;
        LoadProfiles();
        _processTimer.Tick += (_, _) => CheckTunnel();
        _processTimer.Start();
    }

    private async void Import_Click(object sender, RoutedEventArgs e)
    {
        var input = ImportBox.Text.Trim();
        if (input.Length == 0) return;
        SetBusy(true, "Получаю и разбираю конфиг…");
        try
        {
            string content = ImportBox.Text;
            if (Uri.TryCreate(input, UriKind.Absolute, out var url) && url.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase))
            {
                using var response = await Http.GetAsync(url);
                response.EnsureSuccessStatusCode();
                content = await response.Content.ReadAsStringAsync();
            }
            else if (Uri.TryCreate(input, UriKind.Absolute, out url) && !input.Contains("://", StringComparison.Ordinal))
            {
                throw new InvalidOperationException("Вставь ссылку прокси, список URI или HTTPS-ссылку подписки.");
            }

            var json = await RunCoreAsync("parse-report", content);
            var report = JsonSerializer.Deserialize<ImportReport>(json, JsonOptions) ?? new();
            var warning = report.Skipped.Warning();
            if (report.Nodes.Count == 0)
                throw new InvalidOperationException(warning ?? "В конфигурации не найдено поддерживаемых точек.");
            var known = _nodes.Select(n => n.RawUri).ToHashSet(StringComparer.Ordinal);
            var added = 0;
            foreach (var node in report.Nodes)
            {
                if (known.Add(node.RawUri)) { _nodes.Add(node); added++; }
            }
            SaveProfiles();
            if (NodesList.SelectedItem is null && _nodes.Count > 0) NodesList.SelectedIndex = 0;
            ImportBox.Clear();
            var message = added > 0 ? $"Импортировано точек: {added}" : "Эти точки уже есть в списке.";
            SetMessage(warning is null ? message : $"{message}\n{warning}", false);
        }
        catch (Exception ex) { SetMessage(ex.Message, true); }
        finally { SetBusy(false); }
    }

    private async void Connect_Click(object sender, RoutedEventArgs e)
    {
        if (_tunnel is { HasExited: false })
        {
            try { _tunnel.Kill(entireProcessTree: true); _tunnel.Dispose(); _tunnel = null; }
            catch (Exception ex) { SetMessage($"Не удалось остановить туннель: {ex.Message}", true); }
            CheckTunnel();
            return;
        }
        if (_nodes.Count == 0) { SetMessage("Сначала импортируй конфиг или подписку.", true); return; }
        if (NodesList.SelectedItem is not Node selected) { SetMessage("Выбери точку для подключения.", true); return; }

        SetBusy(true, "Подготавливаю Smart Engine…");
        try
        {
            var mode = (ModeBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "auto";
            var request = new { raw_uris = _nodes.Select(n => n.RawUri).ToArray(), selected_raw_uri = selected.RawUri, mode };
            var smartInput = JsonSerializer.Serialize(request);
            var config = await RunCoreAsync("smart-config", smartInput);
            var appData = Path.GetDirectoryName(_dataPath)!;
            Directory.CreateDirectory(appData);
            var configPath = Path.Combine(appData, "active-config.json");
            await File.WriteAllTextAsync(configPath, config, new UTF8Encoding(false));

            var singBox = Path.Combine(AppContext.BaseDirectory, "sing-box.exe");
            if (!File.Exists(singBox)) throw new FileNotFoundException("Рядом с Wisp.exe не найден sing-box.exe. Скачай полный Windows build artifact.");
            var check = await RunProcessAsync(singBox, $"check -c \"{configPath}\"", capture: true);
            if (check.ExitCode != 0) throw new InvalidOperationException($"sing-box отклонил конфиг: {check.Output.Trim()}");

            var start = new ProcessStartInfo(singBox, $"run -c \"{configPath}\"")
            {
                WorkingDirectory = AppContext.BaseDirectory,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            _tunnel = Process.Start(start) ?? throw new InvalidOperationException("Не удалось запустить sing-box.");
            _tunnel.ErrorDataReceived += (_, args) => { if (!string.IsNullOrWhiteSpace(args.Data)) Dispatcher.Invoke(() => SetMessage(args.Data, true)); };
            _tunnel.BeginErrorReadLine();
            await Task.Delay(900);
            CheckTunnel();
        }
        catch (Exception ex) { SetMessage(ex.Message, true); }
        finally { SetBusy(false); }
    }

    private void NodesList_SelectionChanged(object sender, SelectionChangedEventArgs e) { }

    private async Task<string> RunCoreAsync(string command, string input)
    {
        var executable = Path.Combine(AppContext.BaseDirectory, "wisp-windows-core.exe");
        if (!File.Exists(executable)) throw new FileNotFoundException("Рядом с Wisp.exe не найден Rust helper wisp-windows-core.exe.");
        var result = await RunProcessAsync(executable, command, input, capture: true);
        if (result.ExitCode != 0) throw new InvalidOperationException(result.Output.Trim());
        return result.Output;
    }

    private static async Task<(int ExitCode, string Output)> RunProcessAsync(string executable, string arguments, string? input = null, bool capture = false)
    {
        var start = new ProcessStartInfo(executable, arguments) { UseShellExecute = false, CreateNoWindow = true };
        if (capture) { start.RedirectStandardOutput = true; start.RedirectStandardError = true; }
        if (input is not null) start.RedirectStandardInput = true;
        using var process = Process.Start(start) ?? throw new InvalidOperationException("Не удалось запустить процесс.");
        var stdout = capture ? process.StandardOutput.ReadToEndAsync() : Task.FromResult("");
        var stderr = capture ? process.StandardError.ReadToEndAsync() : Task.FromResult("");
        if (input is not null) { await process.StandardInput.WriteAsync(input); process.StandardInput.Close(); }
        await process.WaitForExitAsync();
        var output = (await stdout) + (await stderr);
        return (process.ExitCode, output);
    }

    private void LoadProfiles()
    {
        try
        {
            if (!File.Exists(_dataPath)) return;
            var protectedData = File.ReadAllBytes(_dataPath);
            var data = ProtectedData.Unprotect(protectedData, null, DataProtectionScope.CurrentUser);
            var saved = JsonSerializer.Deserialize<List<Node>>(data, JsonOptions) ?? [];
            foreach (var node in saved) _nodes.Add(node);
            if (_nodes.Count > 0) NodesList.SelectedIndex = 0;
        }
        catch (Exception ex) { SetMessage($"Не удалось прочитать локальные профили: {ex.Message}", true); }
    }

    private void SaveProfiles()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_dataPath)!);
        var data = JsonSerializer.SerializeToUtf8Bytes(_nodes.ToArray());
        var protectedData = ProtectedData.Protect(data, null, DataProtectionScope.CurrentUser);
        File.WriteAllBytes(_dataPath, protectedData);
    }

    private void CheckTunnel()
    {
        if (_tunnel is { HasExited: false })
        {
            StatusText.Text = "Туннель запущен";
            ConnectButton.Content = "Отключиться";
            return;
        }
        if (_tunnel is not null)
        {
            var code = _tunnel.ExitCode;
            _tunnel.Dispose(); _tunnel = null;
            SetMessage($"sing-box завершился (код {code}). Проверь журнал или повтори подключение от администратора.", true);
        }
        StatusText.Text = "Не подключено";
        ConnectButton.Content = "Подключиться";
    }

    private void SetBusy(bool busy, string? message = null)
    {
        ImportBox.IsEnabled = !busy;
        ConnectButton.IsEnabled = !busy;
        if (message is not null) SetMessage(message, false);
    }

    private void SetMessage(string text, bool isError)
    {
        MessageText.Text = text;
        MessageText.Foreground = isError ? System.Windows.Media.Brushes.Salmon : (System.Windows.Media.Brush)FindResource("Muted");
    }
}
