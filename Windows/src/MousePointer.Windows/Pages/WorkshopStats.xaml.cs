using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MousePointer.Core.Localization;
using MousePointer.Windows.Services;

namespace MousePointer.Windows.Pages;

public sealed partial class WorkshopStats : UserControl
{
    public event RoutedEventHandler? AuthorRequested;

    public WorkshopStats() => InitializeComponent();

    internal void SetItem(WorkshopItemInfo item, bool library = false)
    {
        VoteCaption.Text = Loc.T(library || item.VoteCount == 0 ? "评价" : "赞");
        DetailVotesText.Text = item.VoteCount == 0 ? "—" : item.VotesUp.ToString();
        DetailSubsText.Text = library && item.TimeCreated == 0 ? "—" : item.SubscriberText;
        DetailAuthorText.Text = item.AuthorText;
        DetailAvatar.ProfilePicture = item.Avatar;
        AuthorButton.IsEnabled = item.OwnerSteamId != 0;
        ToolTipService.SetToolTip(AuthorButton, Loc.F("查看「{0}」的更多作品", item.AuthorText));
    }

    private void Author_Click(object sender, RoutedEventArgs e) => AuthorRequested?.Invoke(sender, e);
}
