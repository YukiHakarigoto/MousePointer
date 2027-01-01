using MousePointer.Core.Services;

namespace MousePointer.Core.Tests;

internal static class TestLibrary
{
    // A missing workshop argument would merge the signed-in user's subscriptions into the fixture.
    public static CursorLibraryService Create(string path) =>
        new(path, Path.Combine(path, ".test-workshop"));
}
