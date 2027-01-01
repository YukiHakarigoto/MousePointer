using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using MousePointer.Core.Localization;
using MousePointer.Core.Models;
using MousePointer.Core.Services;
using MousePointer.Windows.Helpers;
using MousePointer.Windows.Localization;
using MousePointer.Windows.Services;
using Windows.System;
using Windows.ApplicationModel.DataTransfer;
using static MousePointer.Core.Services.ProjectPublishing;

namespace MousePointer.Windows.Pages;

public sealed partial class ProjectForm : ContentDialog
{
    private readonly ThemeEditorSession _session;
    private readonly EditorWindow _owner;
    private readonly SteamWorkshopService _workshop = new();
    private ThemeMetadata Project => _session.Metadata;
    private static SteamService Steam => SteamService.Shared;
    public static bool IsMine(ThemeMetadata project) => LinkedId(project, Steam.SteamId) != null;
    private ulong? CurrentId => LinkedId(Project, Steam.SteamId);
    private string Mode => (Destination.SelectedItem as ComboBoxItem)?.Tag as string ?? "new";
    private WorkshopItemInfo? Selected => OtherItems.SelectedItem as WorkshopItemInfo;
    private ulong? Target => Mode switch { "current" => CurrentId, "other" => Selected?.Id, _ => null };
    private string? OnlineVersion => Mode switch { "current" => Project.Workshop?.LastPublishedVersion, "other" => Selected?.ItemVersion, _ => null };
    private bool NeedsRights => Mode == "new" && !IsMine(Project) && ulong.TryParse(Project.Workshop?.PublishedFileId, out var id) && id != 0;
    private string _customAuthor = "";
    private readonly List<string> _tags = [];
    private bool _ready, _busy, _discard, _syncLicense, _querying, _done;
    private string? _link;
    private ulong? _publishedId;
    public ulong? RequestedWorkshopItemId { get; private set; }
    private Draft? _baseline;
    private static Visibility Show(bool show) => show ? Visibility.Visible : Visibility.Collapsed;
    private static readonly (string Id, string Name)[] Licenses =
    [
        ("allRightsReserved", "保留所有权利（All Rights Reserved）"), ("cc0", "CC0 1.0 公共领域"),
        ("ccBy", "CC BY 4.0（署名）"), ("ccBySa", "CC BY-SA 4.0（署名-相同方式共享）"),
        ("ccByNd", "CC BY-ND 4.0（署名-禁止演绎）"), ("ccByNc", "CC BY-NC 4.0（署名-非商业性使用）"),
        ("ccByNcSa", "CC BY-NC-SA 4.0（署名-非商业-相同方式共享）"), ("ccByNcNd", "CC BY-NC-ND 4.0（署名-非商业-禁止演绎）")
    ];
    private record Draft(string Name, string Description, string Author, bool Nickname, string Version,
        string Tags, string License, string AuthorUrl, string ProjectUrl, bool Auto, string Color, byte[]? Cover);
    private string? _quickInput;
    private string[] Tags => UserTags((_quickInput == null ? _tags : Enumerable.Empty<string>()).Concat(TagsField.Text.Split([',', '，', '、', ';', '；', ' ', '\n', '\t'])));
    private Draft Snapshot() => new(NameField.Text.Trim(), DescriptionField.Text.Trim(), AuthorField.Text.Trim(),
        SteamName.IsChecked == true, VersionField.Text.Trim(), string.Join("\n", Tags),
        Licenses[Math.Max(0, License.SelectedIndex)].Id, AuthorUrlField.Text.Trim(), ProjectUrlField.Text.Trim(),
        AutoColor.IsChecked == true, AutoColor.IsChecked == true ? "" : Hex.Text.Trim().ToUpperInvariant(), _cover);

    public ProjectForm(ThemeEditorSession session, EditorWindow owner, bool publish)
    {
        _session = session;
        _owner = owner;
        InitializeComponent();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(this, Loc.T("项目信息与发布"));
        ProjectSubtitle.Text = session.Summary.Name;
        AuthorBadge.Visibility = Show(Steam.IsAvailable && !string.IsNullOrWhiteSpace(Steam.PersonaName));
        AccountName.Text = Steam.PersonaName;
        CloseButtonText = Loc.T("关闭");
        SecondaryButtonText = Loc.T("保存");
        PrimaryButtonText = Loc.T("发布至创意工坊");
        IsPrimaryButtonEnabled = IsSecondaryButtonEnabled = false;
        NameField.Text = Project.Name ?? session.Summary.Name;
        DescriptionField.Text = Project.Description ?? "";
        SteamName.IsChecked = Project.AuthorMode == "steam" || (Project.AuthorMode is null && string.IsNullOrWhiteSpace(Project.Author));
        _customAuthor = Project.AuthorCustom ?? Project.Author ?? "";
        UpdateAuthor();
        VersionField.Text = ResolveVersion(Project.Version, publish && IsMine(Project) ? Project.Workshop?.LastPublishedVersion : null);
        _tags.AddRange(UserTags(Project.Tags ?? []));
        RenderTags();
        foreach (var option in Licenses) License.Items.Add(Loc.T(option.Name));
        License.SelectedIndex = Math.Max(0, Array.FindIndex(Licenses, l => l.Id == Project.License));
        AuthorUrlField.Text = Project.AuthorUrl ?? "";
        ProjectUrlField.Text = Project.ProjectUrl ?? "";
        PublishIntent.IsChecked = publish;
        Audience.SelectedIndex = Project.Workshop?.Visibility switch { "friends" => 1, "private" => 2, _ => 0 };
        BuildDestinations();
        InitPoster();
        _baseline = Snapshot();
        _ready = true;
        UpdateActions();
        Opened += (_, _) =>
        {
            UiLocalizer.Localize(this);
            FormScroll.Focus(FocusState.Programmatic);
            _ = RefreshPreviewAsync();
        };
        Closed += (_, _) => { _ready = false; _previewGeneration++; _overview?.Dispose(); };
    }

    private void BuildDestinations()
    {
        Destination.Items.Clear();
        void Option(string label, string tag) => Destination.Items.Add(new ComboBoxItem { Content = Loc.T(label), Tag = tag });
        if (CurrentId != null) Option("更新当前作品", "current");
        if (CurrentId == null) Option("新建作品", "new");
        Option("更新其他作品", "other");
        if (CurrentId != null) Option("新建作品", "new");
        Destination.SelectedIndex = 0;
    }

    private void UpdateAuthor()
    {
        var nickname = SteamName.IsChecked == true;
        AuthorField.IsEnabled = !nickname;
        AuthorField.Text = nickname ? (string.IsNullOrWhiteSpace(Steam.PersonaName) ? Project.Author ?? "" : Steam.PersonaName) : _customAuthor;
        NicknameHint.Visibility = Show(nickname && string.IsNullOrWhiteSpace(Steam.PersonaName));
    }

    private void SteamName_Click(object sender, RoutedEventArgs e)
    {
        if (SteamName.IsChecked == true) _customAuthor = AuthorField.Text;
        UpdateAuthor();
        UpdateActions();
    }

    private void Minor_Click(object sender, RoutedEventArgs e) => VersionField.Text = Bump(VersionField.Text, ((Button)sender).Tag as string == "1" ? 1 : -1);
    private void Major_Click(object sender, RoutedEventArgs e)
    {
        VersionField.Text = Bump(VersionField.Text, 0, true);
        MajorButton.IsEnabled = false;
    }

    private void Tags_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter && _quickInput == null) { e.Handled = true; AddTags_Click(sender, e); }
    }

    private void EditTags_Click(object sender, RoutedEventArgs e)
    {
        if (_quickInput != null)
        {
            EndBatchEdit(_quickInput);
            return;
        }
        var tags = Tags;
        _quickInput = TagsField.Text;
        ChipScroll.Visibility = Visibility.Collapsed;
        TagsField.AcceptsReturn = true;
        TagsField.TextWrapping = TextWrapping.Wrap;
        TagsField.Height = 78;
        TagsField.Text = string.Join(", ", tags);
        EditTagsButton.Content = Loc.T("取消批量编辑");
        ApplyTagsButton.Content = Loc.T("完成");
        TagsField.Focus(FocusState.Programmatic);
    }

    private void EndBatchEdit(string text)
    {
        _quickInput = null;
        TagsField.Text = text;
        TagsField.AcceptsReturn = false;
        TagsField.TextWrapping = TextWrapping.NoWrap;
        TagsField.Height = double.NaN;
        ChipScroll.Visibility = Show(_tags.Count != 0);
        EditTagsButton.Content = Loc.T("批量编辑");
        ApplyTagsButton.Content = Loc.T("添加");
        UpdateActions();
    }

    private void AddTags_Click(object sender, RoutedEventArgs e)
    {
        var tags = Tags;
        _tags.Clear();
        _tags.AddRange(tags);
        EndBatchEdit("");
        RenderTags();
        UpdateActions();
    }
    private void RenderTags()
    {
        TagChips.Children.Clear();
        foreach (var tag in _tags)
        {
            var chip = new Button { Content = tag + "  ×", CornerRadius = new CornerRadius(15), FontSize = 12 };
            chip.Click += (_, _) => { _tags.Remove(tag); RenderTags(); UpdateActions(); };
            TagChips.Children.Add(chip);
        }
        ChipScroll.Visibility = Show(_tags.Count != 0);
    }

    private async void PasteLink_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var data = Clipboard.GetContent();
            if (!data.Contains(StandardDataFormats.Text)) return;
            var text = await data.GetTextAsync();
            if (!_ready || _busy || _done) return;
            var field = ((Button)sender).Tag as string == nameof(AuthorUrlField) ? AuthorUrlField : ProjectUrlField;
            field.Text = text.Trim();
        }
        catch (Exception ex) { Feedback.Text = ex.Message; }
    }

    private void ShowLicense_Click(object sender, RoutedEventArgs e) => License.Visibility = Show(License.Visibility != Visibility.Visible);
    private void PublicDomain_Click(object sender, RoutedEventArgs e) => License.SelectedIndex = PublicDomain.IsChecked == true ? 1 : 0;
    private void AnswersChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_syncLicense || !_ready) return;
        License.SelectedIndex = Sharing.SelectedIndex == 0 ? 0 : (Commerce.SelectedIndex == 1 ? 2 : 5) + Adaptation.SelectedIndex;
    }

    private void LicenseChanged(object sender, SelectionChangedEventArgs e)
    {
        if (License.SelectedIndex < 0) return;
        _syncLicense = true;
        var i = License.SelectedIndex;
        PublicDomain.IsChecked = i == 1;
        Questions.Visibility = Show(i != 1);
        Sharing.SelectedIndex = i >= 2 ? 1 : 0;
        Adaptation.Visibility = Commerce.Visibility = Show(i >= 2);
        Adaptation.SelectedIndex = i < 2 ? 0 : (i - 2) % 3;
        Commerce.SelectedIndex = i is >= 2 and <= 4 ? 1 : 0;
        LicenseSummary.Text = Loc.T(Licenses[i].Name) + "\n" + Loc.T(i switch
        {
            0 => "保留所有权利。其他人不能改编或重新分发本作品；如需使用请联系作者。",
            1 => "公共领域：可自由复制、改编和分发（含商业用途），无需署名。",
            _ => "使用时必须署名作者。"
        });
        _syncLicense = false;
        UpdateActions();
    }

    private void DraftChanged(object sender, TextChangedEventArgs e) => UpdateActions();
    private void PublishIntent_Click(object sender, RoutedEventArgs e) => UpdateActions();
    private void Rights_Click(object sender, RoutedEventArgs e) => UpdateActions();
    private void Other_Changed(object sender, SelectionChangedEventArgs e) => UpdateActions();
    private void Destination_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (!_ready) return;
        UpdateActions();
        if (Mode == "other" && OtherItems.Items.Count == 0) _ = LoadWorksAsync();
    }
    private async void Reload_Click(object sender, RoutedEventArgs e) => await LoadWorksAsync();
    private async Task LoadWorksAsync()
    {
        if (_querying || !Steam.IsAvailable) return;
        _querying = true;
        QueryHint.Text = Loc.T("加载中…");
        try
        {
            var found = new List<WorkshopItemInfo>();
            for (var page = 1; _ready; page++)
            {
                var result = await _workshop.QueryUserAsync(false, page);
                var count = found.Count;
                found.AddRange(result.Where(x => x.OwnerSteamId != 0 && x.OwnerSteamId == Steam.SteamId &&
                    x.Id != CurrentId && found.All(old => old.Id != x.Id)));
                if (result.Count < 50 || found.Count == count) break;
            }
            if (!_ready) return;
            OtherItems.ItemsSource = found;
            QueryHint.Text = found.Count == 0 ? Loc.T("没有可更新的其他作品。") : "";
        }
        catch (Exception ex) { QueryHint.Text = ex.Message; }
        finally { _querying = false; UpdateActions(); }
    }

    private void UpdateActions()
    {
        if (!_ready) return;
        var draft = Snapshot();
        var intent = PublishIntent.IsChecked == true;
        var links = ValidLink(draft.AuthorUrl) && ValidLink(draft.ProjectUrl);
        var valid = draft.Name.Length > 0 && links && (draft.Auto || ParseColor() != null);
        LinkError.Visibility = Show(!links);
        VersionHint.Visibility = Show(OnlineVersion != null);
        VersionHint.Text = Loc.F("线上版本 {0}，本次将发布 v{1}", OnlineVersion, ResolveVersion(draft.Version, OnlineVersion));
        WorkshopState.Text = !Steam.IsAvailable ? Loc.T("需要 Steam") :
            intent && Target is { } id ? Loc.F(Mode == "current" ? "将更新当前作品 #{0}" : "将更新作品 #{0}", id) :
            Loc.T(CurrentId != null ? "已发布到创意工坊" : NeedsRights ? "来自其他作者的工坊作品" : "尚未发布");
        PublishFields.Visibility = Show(intent && Steam.IsAvailable);
        OtherPanel.Visibility = Show(Mode == "other");
        RightsPanel.Visibility = Show(NeedsRights);
        var version = ResolveVersion(draft.Version, OnlineVersion);
        PublishHint.Text = !intent ? Loc.T("仅保存项目信息，不会上传到创意工坊。") :
            !Steam.IsAvailable ? Loc.T("请先运行并登录 Steam，再使用 Steam 版发布作品。") :
            Mode == "new" ? Loc.F("将作为新作品发布为 v{0}", version) :
            Target == null ? Loc.T("选择要更新的作品") : Loc.F("更新作品 #{0} 至 v{1}", Target, version);
        TargetText.Text = Mode switch
        {
            "current" => Project.Workshop?.Title ?? Project.Name ?? "",
            "other" => Selected?.DisplayTitle ?? "",
            _ => Loc.T("将作为新作品发布：在创意工坊新建一个条目，与已有作品互不影响。")
        };
        PrimaryButtonText = Loc.T(Mode == "new" ? "发布至创意工坊" : "更新创意工坊作品");
        IsSecondaryButtonEnabled = !_busy && !_done && valid && draft != _baseline;
        IsPrimaryButtonEnabled = !_busy && !_done && intent && valid && Steam.IsAvailable && Steam.SteamId != 0 &&
            (Mode == "new" || Target is > 0) && (!NeedsRights || Rights.IsChecked == true);
        Fields.IsEnabled = !_busy && !_done;
    }

    private void Form_Closing(ContentDialog sender, ContentDialogClosingEventArgs args)
    {
        if (_busy) { args.Cancel = true; return; }
        if (_discard || _done || Snapshot() == _baseline) return;
        args.Cancel = true;
        DiscardPanel.Visibility = Visibility.Visible;
    }

    private void Keep_Click(object sender, RoutedEventArgs e) => DiscardPanel.Visibility = Visibility.Collapsed;
    private void Discard_Click(object sender, RoutedEventArgs e) { _discard = true; Hide(); }

    private async void Save_Click(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        args.Cancel = true;
        await CommitAsync(false);
    }

    private async void Publish_Click(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        args.Cancel = true;
        await CommitAsync(true);
    }

    private async Task CommitAsync(bool publish)
    {
        if (_busy || _done || !(publish ? IsPrimaryButtonEnabled : IsSecondaryButtonEnabled)) return;
        var target = Target;
        var account = Steam.SteamId;
        _busy = true;
        DiscardPanel.Visibility = WorkshopLink.Visibility = Visibility.Collapsed;
        UpdateActions();
        Feedback.Text = Loc.T("正在保存…");
        try
        {
            if (publish && target is { } id)
            {
                var online = await _workshop.FetchDetailAsync(id);
                if (online is null || online.OwnerSteamId != account || account == 0)
                    throw new InvalidOperationException(Loc.T("无法确认作品归属，请刷新后重试。"));
                VersionField.Text = ResolveVersion(ResolveVersion(VersionField.Text, OnlineVersion), online.ItemVersion);
            }
            AddTags_Click(this, new RoutedEventArgs());
            var draft = Snapshot();
            var background = BackgroundSettings();
            var tags = Tags;
            var version = ResolveVersion(draft.Version, null);
            var coverChanged = _baseline?.Cover != draft.Cover;
            var author = draft.Nickname ? _customAuthor : draft.Author;
            await Task.Run(() => _session.SaveProjectInfo(project =>
            {
                project.Name = draft.Name;
                project.Author = draft.Author;
                project.AuthorMode = draft.Nickname ? "steam" : "custom";
                project.AuthorCustom = author;
                project.Description = draft.Description;
                project.Version = version;
                project.Tags = tags.ToList();
                project.License = draft.License;
                project.AuthorUrl = draft.AuthorUrl;
                project.ProjectUrl = draft.ProjectUrl;
                project.PosterBackground = background;
            }, coverChanged, draft.Cover));
            _baseline = draft;
            ProjectSubtitle.Text = draft.Name;
            Feedback.Text = Loc.T("已保存");
            if (!publish) return;
            if (account == 0 || Steam.SteamId != account) throw new InvalidOperationException(Loc.T("无法确认作品归属，请刷新后重试。"));
            var lines = new List<string>();
            if (draft.AuthorUrl.Length > 0) lines.Add("作者主页：" + draft.AuthorUrl);
            if (draft.ProjectUrl.Length > 0) lines.Add("作品宣传页：" + draft.ProjectUrl);
            lines.Add("MousePointer 版本：v" + version);
            lines.Add("许可证：" + Licenses[License.SelectedIndex].Name);
            var request = new WorkshopPublishRequest
            {
                Theme = _session.Summary, Title = draft.Name, Version = version, ExistingPublishedFileId = target,
                Description = (draft.Description + "\n\n" + string.Join("\n", lines)).TrimStart(),
                Tags = ["鼠标指针", .. tags.Take(31)], ChangeNote = ChangeNote.Text.Trim(), HasCustomCover = draft.Cover != null,
                Visibility = Audience.SelectedIndex switch { 1 => "friends", 2 => "private", _ => "public" },
                PublicationSaved = info =>
                {
                    _session.AcceptPublication(info);
                    if (target == null) BuildDestinations();
                }
            };
            var result = await new SteamWorkshopPublisherService().PublishAsync(request, stage => Feedback.Text = Loc.T(stage));
            Feedback.Text = Loc.T("发布完成");
            _publishedId = result.PublishedFileId;
            SetLink("查看工坊页面", $"https://steamcommunity.com/sharedfiles/filedetails/?id={result.PublishedFileId}");
            CopyLink.Visibility = Visibility.Visible;
            _done = true;
        }
        catch (WorkshopLegalAgreementException)
        {
            Feedback.Text = Loc.T("需要同意创意工坊法律协议");
            SetLink("打开协议页面", "https://steamcommunity.com/sharedfiles/workshoplegalagreement");
        }
        catch (Exception ex) { Feedback.Text = ex.Message; }
        finally { _busy = false; UpdateActions(); }
    }

    private void SetLink(string text, string url)
    {
        _link = url;
        WorkshopLink.Content = Loc.T(text);
        WorkshopLink.Visibility = Visibility.Visible;
    }

    private void CopyLink_Click(object sender, RoutedEventArgs e)
    {
        if (!_done || _link == null) return;
        try
        {
            var data = new DataPackage();
            data.SetText(_link);
            Clipboard.SetContent(data);
            Feedback.Text = Loc.T("已复制分享链接");
        }
        catch (Exception ex) { Feedback.Text = ex.Message; }
    }

    private async void WorkshopLink_Click(object sender, RoutedEventArgs e)
    {
        if (_done && _publishedId is { } id)
        {
            RequestedWorkshopItemId = id;
            Hide();
            return;
        }
        if (_link != null) await ExternalLinkService.OpenAsync(_link, XamlRoot, WorkshopLink);
    }
}
