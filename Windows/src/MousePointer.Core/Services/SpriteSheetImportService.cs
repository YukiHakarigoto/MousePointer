using System.Drawing;

namespace MousePointer.Core.Services;

/// <summary>Manual sprite-sheet splitting used by the editor's "import as sprite sheet" action.</summary>
public static class SpriteSheetImportService
{
    public static (int Rows, int Columns) Guess(Bitmap source)
    {
        if (source.Width <= 0 || source.Height <= 0) return (1, 1);
        if (source.Height % source.Width == 0)
        {
            var rows = source.Height / source.Width;
            if (rows is >= 2 and <= 64) return (rows, 1);
        }
        if (source.Width % source.Height == 0)
        {
            var cols = source.Width / source.Height;
            if (cols is >= 2 and <= 64) return (1, cols);
        }
        return (1, 1);
    }

    public static List<Bitmap> Slice(Bitmap source, int rows, int columns)
    {
        if (rows < 1 || columns < 1 || rows > 256 || columns > 256) throw new InvalidDataException("精灵图行列数无效。");
        if (source.Width % columns != 0 || source.Height % rows != 0) throw new InvalidDataException("图片尺寸不能被行列数整除。");
        var width = source.Width / columns;
        var height = source.Height / rows;
        if (width < 1 || height < 1 || (long)width * height * rows * columns > 256_000_000) throw new InvalidDataException("精灵图尺寸过大。");
        var frames = new List<Bitmap>();
        try
        {
            for (var r = 0; r < rows; r++)
            for (var c = 0; c < columns; c++)
                frames.Add(source.Clone(new Rectangle(c * width, r * height, width, height), System.Drawing.Imaging.PixelFormat.Format32bppArgb));
            return frames;
        }
        catch
        {
            foreach (var f in frames) f.Dispose();
            throw;
        }
    }
}
