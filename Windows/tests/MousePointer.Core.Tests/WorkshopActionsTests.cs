using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

public sealed class WorkshopActionsTests
{
    [Theory]
    [InlineData(false, true, false, true, false, WorkshopAction.Subscribe)]
    [InlineData(true, false, true, false, false, WorkshopAction.Download)]
    [InlineData(true, true, true, true, true, WorkshopAction.Update)]
    [InlineData(true, true, false, false, false, WorkshopAction.Import)]
    [InlineData(true, true, false, true, false, WorkshopAction.Apply)]
    [InlineData(true, true, false, true, true, WorkshopAction.Restore)]
    public void Selects_the_action_for_the_current_item(bool subscribed, bool installed, bool needsUpdate,
        bool inLibrary, bool applied, WorkshopAction expected) =>
        Assert.Equal(expected, WorkshopActions.ForItem(subscribed, installed, needsUpdate, inLibrary, applied));
}
