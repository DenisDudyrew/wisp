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
using System.Windows.Automation;
using System.Windows.Media;
using System.Windows.Media.Animation;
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
    private string Host => Server.Contains(':') && !Server.StartsWith('[') ? $"[{Server}]" : Server;
    [JsonIgnore]
    public string Details => $"{Protocol} · {Host}:{Port}";
    [JsonIgnore]
    public string DisplayName => $"{Name}, {Details}";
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
    private sealed record SavedProfiles(Node[] Nodes, string? SelectedId, string Mode);

    private readonly ObservableCollection<Node> _nodes = [];
    private readonly string _dataPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Wisp", "profiles.dat");
    private Process? _tunnel;
    private bool _busy;
    private readonly DispatcherTimer _processTimer = new() { Interval = TimeSpan.FromSeconds(1) };

    public MainWindow()
    {
        InitializeComponent();
        NodesList.ItemsSource = _nodes;
        LoadProfiles();
        NodesList.SelectionChanged += SaveSelection;
        ModeBox.SelectionChanged += SaveSelection;
        CheckTunnel();
        _processTimer.Tick += (_, _) => CheckTunnel();
        _processTimer.Start();
    }

    private async void Import_Click(object sender, RoutedEventArgs e)
    {
        var input = ImportBox.Text.Trim();
        if (_busy || input.Length == 0) return;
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
            var added = report.Nodes.Where(node => known.Add(node.RawUri)).ToArray();
            var selected = (NodesList.SelectedItem as Node) ?? added.FirstOrDefault();
            if (added.Length > 0)
            {
                SaveProfiles(_nodes.Concat(added), selected?.Id);
                foreach (var node in added) _nodes.Add(node);
                NodesList.SelectedItem = selected;
            }
            ImportBox.Clear();
            ImportPanel.IsExpanded = false;
            var message = added.Length > 0 ? $"Добавлено точек: {added.Length}" : "Эти точки уже в списке";
            SetMessage(warning is null ? message : $"{message}\n{warning}", false);
        }
        catch (Exception ex) { SetMessage(ex.Message, true); }
        finally { SetBusy(false); }
    }

    private async void Connect_Click(object sender, RoutedEventArgs e)
    {
        if (_busy) return;
        if (_tunnel is { HasExited: false })
        {
            try
            {
                _tunnel.Kill(entireProcessTree: true);
                _tunnel.Dispose();
                _tunnel = null;
                SetMessage("", false);
            }
            catch (Exception ex) { SetMessage($"Не удалось остановить туннель: {ex.Message}", true); }
            CheckTunnel();
            return;
        }
        if (NodesList.SelectedItem is not Node selected) return;

        SetBusy(true, "");
        SetConnectionStatus("Подключение…");
        try
        {
            var request = new { raw_uris = _nodes.Select(n => n.RawUri).ToArray(), selected_raw_uri = selected.RawUri, mode = SelectedMode };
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
        }
        catch (Exception ex) { SetMessage(ex.Message, true); }
        finally { SetBusy(false); }
    }

    private string SelectedMode => (ModeBox.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "auto";

    private void ImportPanel_Expanded(object sender, RoutedEventArgs e) => ImportBox.Focus();

    private void Window_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (CompactPowerIcon is null || ConnectActionText is null) return;
        var narrow = e.NewSize.Width < 345;
        CompactPowerIcon.Visibility = narrow ? Visibility.Visible : Visibility.Collapsed;
        ConnectActionText.Visibility = narrow ? Visibility.Collapsed : Visibility.Visible;
    }

    private void PointsScroll_Changed(object sender, ScrollChangedEventArgs e)
    {
        var compact = e.VerticalOffset >= 56;
        if (ConnectButton is null || (ConnectButton.Visibility == Visibility.Visible) == compact) return;
        StatusText.Visibility = compact ? Visibility.Visible : Visibility.Hidden;
        ConnectButton.Visibility = compact ? Visibility.Visible : Visibility.Hidden;
        RoundConnectButton.Visibility = compact ? Visibility.Hidden : Visibility.Visible;
        if (SystemParameters.ClientAreaAnimation)
        {
            var revealed = compact ? ConnectButton : RoundConnectButton;
            revealed.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(160)));
        }
    }

    private void SaveSelection(object sender, SelectionChangedEventArgs e)
    {
        if (_busy || _nodes.Count == 0) return;
        try { SaveProfiles(_nodes, (NodesList.SelectedItem as Node)?.Id); }
        catch (Exception ex) { SetMessage($"Не удалось сохранить выбор: {ex.Message}", true); }
        CheckTunnel();
    }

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
            using var document = JsonDocument.Parse(data);
            var saved = document.RootElement.ValueKind == JsonValueKind.Array
                ? new SavedProfiles(document.RootElement.Deserialize<Node[]>(JsonOptions) ?? [], null, "auto")
                : document.RootElement.Deserialize<SavedProfiles>(JsonOptions);
            if (saved is null) return;
            foreach (var node in saved.Nodes) _nodes.Add(node);
            NodesList.SelectedItem = _nodes.FirstOrDefault(node => node.Id == saved.SelectedId) ?? _nodes.FirstOrDefault();
            if (ModeBox.Items.OfType<ComboBoxItem>().FirstOrDefault(item => Equals(item.Tag, saved.Mode)) is { } mode)
                ModeBox.SelectedItem = mode;
        }
        catch (Exception ex) { SetMessage($"Не удалось прочитать локальные профили: {ex.Message}", true); }
    }

    private void SaveProfiles(IEnumerable<Node> nodes, string? selectedId)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_dataPath)!);
        var data = JsonSerializer.SerializeToUtf8Bytes(new SavedProfiles(nodes.ToArray(), selectedId, SelectedMode));
        var protectedData = ProtectedData.Protect(data, null, DataProtectionScope.CurrentUser);
        var temporaryPath = $"{_dataPath}.{Guid.NewGuid():N}.tmp";
        try
        {
            File.WriteAllBytes(temporaryPath, protectedData);
            File.Move(temporaryPath, _dataPath, overwrite: true);
        }
        finally
        {
            File.Delete(temporaryPath);
        }
    }

    private void CheckTunnel()
    {
        if (_busy) return;
        if (_tunnel is { HasExited: true })
        {
            var code = _tunnel.ExitCode;
            _tunnel.Dispose(); _tunnel = null;
            SetMessage($"sing-box завершился (код {code}). Проверь журнал или повтори подключение от администратора.", true);
        }
        var running = _tunnel is not null;
        var selected = NodesList.SelectedItem as Node;
        SetConnectionStatus(running ? "Туннель запущен"
            : _nodes.Count == 0 ? "Добавьте точку для подключения" : "Не подключено");
        SelectedPointText.Text = running ? "" : selected?.Name ?? "";
        SelectedPointText.Visibility = string.IsNullOrEmpty(SelectedPointText.Text) ? Visibility.Collapsed : Visibility.Visible;
        ReconnectHint.Visibility = running ? Visibility.Visible : Visibility.Collapsed;
        EmptyText.Visibility = _nodes.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        ModeBox.IsEnabled = _nodes.Count > 0;
        var action = running ? "Отключить VPN" : "Подключить VPN";
        ConnectActionText.Text = action;
        ConnectButton.ToolTip = action;
        RoundConnectButton.ToolTip = action;
        AutomationProperties.SetName(ConnectButton, action);
        AutomationProperties.SetName(RoundConnectButton, action);
        RoundConnectButton.Background = (Brush)FindResource(running ? "Acid" : "PowerSurface");
        RoundConnectButton.Foreground = (Brush)FindResource(running ? "AcidDeep" : "Acid");
        ConnectButton.IsEnabled = RoundConnectButton.IsEnabled = running || selected is not null;
    }

    private void SetConnectionStatus(string text) => ExpandedStatusText.Text = StatusText.Text = text;

    private void SetBusy(bool busy, string? message = null)
    {
        _busy = busy;
        ImportPanel.IsEnabled = !busy;
        ModeBox.IsEnabled = !busy;
        NodesList.IsEnabled = !busy;
        if (busy) ConnectButton.IsEnabled = RoundConnectButton.IsEnabled = false;
        else CheckTunnel();
        if (message is not null) SetMessage(message, false);
    }

    private void SetMessage(string text, bool isError)
    {
        MessageText.Text = text;
        MessagePanel.Visibility = string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;
        MessageText.Foreground = isError ? System.Windows.Media.Brushes.Salmon : (System.Windows.Media.Brush)FindResource("Muted");
    }
}
