namespace MousePointer.Core.Services;

public enum WorkshopAction { Subscribe, Download, Update, Import, Apply, Restore }

public static class WorkshopActions
{
    public static WorkshopAction ForItem(bool subscribed, bool installed, bool needsUpdate, bool inLibrary, bool applied)
    {
        if (!subscribed) return WorkshopAction.Subscribe;
        if (!installed) return WorkshopAction.Download;
        if (needsUpdate) return WorkshopAction.Update;
        if (!inLibrary) return WorkshopAction.Import;
        return applied ? WorkshopAction.Restore : WorkshopAction.Apply;
    }
}
