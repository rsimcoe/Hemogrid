param(
    [string]$Source = '',
    [string]$PngOut = '',
    [string]$IcoOut = ''
)

# Hemogrid icon pipeline (Windows PowerShell 5.1, built-in System.Drawing only).
# Strips the outer white background to transparent, crops tightly to the rounded
# tile with uniform padding, writes a 256x256 RGBA PNG and a 6-frame PNG-in-ICO.

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrEmpty($Source)) { $Source = Join-Path $repoRoot 'assets\hemogrid_source.jpg' }
if ([string]::IsNullOrEmpty($PngOut)) { $PngOut = Join-Path $repoRoot 'assets\hemogrid.png' }
if ([string]::IsNullOrEmpty($IcoOut)) { $IcoOut = Join-Path $repoRoot 'assets\hemogrid.ico' }

if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
    Write-Error "Icon source image not found: $Source"
    exit 1
}

$builderSource = @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

public static class HemogridIconBuilder
{
    const int BAND_RADIUS = 2;
    const double FG_LUM = 38.0;
    const double PADDING_RATIO = 0.03;
    static readonly int[] IcoSizes = new int[] { 16, 32, 48, 64, 128, 256 };

    public static void Build(string sourcePath, string pngPath, string icoPath)
    {
        using (Bitmap raw = new Bitmap(sourcePath))
        {
            int w = raw.Width;
            int h = raw.Height;
            if (w < 1 || h < 1) throw new InvalidOperationException("Icon source image is empty.");

            using (Bitmap argb = new Bitmap(w, h, PixelFormat.Format32bppArgb))
            {
                using (Graphics g = Graphics.FromImage(argb))
                {
                    g.CompositingMode = CompositingMode.SourceCopy;
                    g.DrawImage(raw, new Rectangle(0, 0, w, h));
                }

                Rectangle rect = new Rectangle(0, 0, w, h);
                BitmapData data = argb.LockBits(rect, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
                int stride = data.Stride;
                byte[] px = new byte[stride * h];
                Marshal.Copy(data.Scan0, px, 0, px.Length);
                argb.UnlockBits(data);

                bool[] exterior = FloodExterior(px, w, h, stride);
                bool[] band = FindBand(exterior, w, h, BAND_RADIUS);
                ApplyAlpha(px, exterior, band, w, h, stride);

                data = argb.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                Marshal.Copy(px, 0, data.Scan0, px.Length);
                argb.UnlockBits(data);

                int minX, minY, maxX, maxY;
                if (!FindOpaqueBounds(px, w, h, stride, out minX, out minY, out maxX, out maxY))
                    throw new InvalidOperationException("Icon source has no opaque foreground pixels.");

                int bw = maxX - minX + 1;
                int bh = maxY - minY + 1;
                int maxSide = Math.Max(bw, bh);
                int pad = (int)Math.Round(maxSide * PADDING_RATIO);
                if (pad < 1) pad = 1;
                int side = maxSide + 2 * pad;

                using (Bitmap padded = new Bitmap(side, side, PixelFormat.Format32bppArgb))
                {
                    BitmapData pdata = padded.LockBits(new Rectangle(0, 0, side, side), ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
                    int pstride = pdata.Stride;
                    byte[] ppx = new byte[pstride * side];
                    Marshal.Copy(pdata.Scan0, ppx, 0, ppx.Length);

                    int offX = (side - bw) / 2;
                    int offY = (side - bh) / 2;
                    for (int y = 0; y < bh; y++)
                    {
                        int srcRow = (minY + y) * stride + minX * 4;
                        int dstRow = (offY + y) * pstride + offX * 4;
                        Buffer.BlockCopy(px, srcRow, ppx, dstRow, bw * 4);
                    }

                    Marshal.Copy(ppx, 0, pdata.Scan0, ppx.Length);
                    padded.UnlockBits(pdata);

                    string pngDir = Path.GetDirectoryName(pngPath);
                    if (!string.IsNullOrEmpty(pngDir) && !Directory.Exists(pngDir)) Directory.CreateDirectory(pngDir);
                    string icoDir = Path.GetDirectoryName(icoPath);
                    if (!string.IsNullOrEmpty(icoDir) && !Directory.Exists(icoDir)) Directory.CreateDirectory(icoDir);

                    List<byte[]> frames = new List<byte[]>();
                    using (Bitmap master = Resize(padded, 256))
                    {
                        master.Save(pngPath, ImageFormat.Png);
                        for (int i = 0; i < IcoSizes.Length; i++)
                        {
                            int size = IcoSizes[i];
                            if (size == 256)
                            {
                                frames.Add(EncodePng(master));
                            }
                            else
                            {
                                using (Bitmap frame = Resize(padded, size))
                                {
                                    frames.Add(EncodePng(frame));
                                }
                            }
                        }
                    }

                    WriteIco(icoPath, IcoSizes, frames);
                }
            }
        }
    }

    static int Luminance(byte[] px, int offset)
    {
        int b = px[offset];
        int g = px[offset + 1];
        int r = px[offset + 2];
        return (r * 299 + g * 587 + b * 114) / 1000;
    }

    static bool[] FloodExterior(byte[] px, int w, int h, int stride)
    {
        bool[] ext = new bool[w * h];
        int[] stack = new int[w * h];
        int sp = 0;

        for (int x = 0; x < w; x++)
        {
            SeedExterior(px, stride, ext, stack, ref sp, x, 0, w);
            SeedExterior(px, stride, ext, stack, ref sp, x, h - 1, w);
        }
        for (int y = 0; y < h; y++)
        {
            SeedExterior(px, stride, ext, stack, ref sp, 0, y, w);
            SeedExterior(px, stride, ext, stack, ref sp, w - 1, y, w);
        }

        while (sp > 0)
        {
            sp--;
            int idx = stack[sp];
            int x = idx % w;
            int y = idx / w;
            if (x > 0) TryVisit(px, stride, ext, stack, ref sp, x - 1, y, w);
            if (x + 1 < w) TryVisit(px, stride, ext, stack, ref sp, x + 1, y, w);
            if (y > 0) TryVisit(px, stride, ext, stack, ref sp, x, y - 1, w);
            if (y + 1 < h) TryVisit(px, stride, ext, stack, ref sp, x, y + 1, w);
        }
        return ext;
    }

    static void SeedExterior(byte[] px, int stride, bool[] ext, int[] stack, ref int sp, int x, int y, int w)
    {
        int idx = y * w + x;
        if (ext[idx]) return;
        if (Luminance(px, y * stride + x * 4) <= 128) return;
        ext[idx] = true;
        stack[sp] = idx;
        sp++;
    }

    static void TryVisit(byte[] px, int stride, bool[] ext, int[] stack, ref int sp, int x, int y, int w)
    {
        int idx = y * w + x;
        if (ext[idx]) return;
        if (Luminance(px, y * stride + x * 4) <= 128) return;
        ext[idx] = true;
        stack[sp] = idx;
        sp++;
    }

    static bool[] FindBand(bool[] exterior, int w, int h, int radius)
    {
        bool[] band = new bool[w * h];
        for (int y = 0; y < h; y++)
        {
            int y0 = Math.Max(0, y - radius);
            int y1 = Math.Min(h - 1, y + radius);
            for (int x = 0; x < w; x++)
            {
                bool e = exterior[y * w + x];
                int x0 = Math.Max(0, x - radius);
                int x1 = Math.Min(w - 1, x + radius);
                bool mixed = false;
                for (int yy = y0; yy <= y1 && !mixed; yy++)
                {
                    int row = yy * w;
                    for (int xx = x0; xx <= x1; xx++)
                    {
                        if (exterior[row + xx] != e)
                        {
                            mixed = true;
                            break;
                        }
                    }
                }
                band[y * w + x] = mixed;
            }
        }
        return band;
    }

    static void ApplyAlpha(byte[] px, bool[] exterior, bool[] band, int w, int h, int stride)
    {
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                int off = y * stride + x * 4;
                int idx = y * w + x;
                double alpha;
                if (!band[idx])
                {
                    alpha = exterior[idx] ? 0.0 : 1.0;
                }
                else
                {
                    int lum = Luminance(px, off);
                    alpha = (255.0 - lum) / (255.0 - FG_LUM);
                    if (alpha < 0.0) alpha = 0.0;
                    if (alpha > 1.0) alpha = 1.0;
                }

                if (alpha <= 0.02)
                {
                    px[off] = 0;
                    px[off + 1] = 0;
                    px[off + 2] = 0;
                    px[off + 3] = 0;
                }
                else if (alpha >= 0.98)
                {
                    px[off + 3] = 255;
                }
                else
                {
                    double inv = 1.0 - alpha;
                    double bg = inv * 255.0;
                    double fb = (px[off] - bg) / alpha;
                    double fg = (px[off + 1] - bg) / alpha;
                    double fr = (px[off + 2] - bg) / alpha;
                    px[off] = ClampByte(fb);
                    px[off + 1] = ClampByte(fg);
                    px[off + 2] = ClampByte(fr);
                    int a = (int)Math.Round(alpha * 255.0);
                    if (a < 0) a = 0;
                    if (a > 255) a = 255;
                    px[off + 3] = (byte)a;
                }
            }
        }
    }

    static byte ClampByte(double value)
    {
        if (value <= 0.0) return 0;
        if (value >= 255.0) return 255;
        return (byte)Math.Round(value);
    }

    static bool FindOpaqueBounds(byte[] px, int w, int h, int stride, out int minX, out int minY, out int maxX, out int maxY)
    {
        minX = w;
        minY = h;
        maxX = -1;
        maxY = -1;
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                if (px[y * stride + x * 4 + 3] > 8)
                {
                    if (x < minX) minX = x;
                    if (x > maxX) maxX = x;
                    if (y < minY) minY = y;
                    if (y > maxY) maxY = y;
                }
            }
        }
        return maxX >= minX && maxY >= minY;
    }

    static Bitmap Resize(Bitmap source, int size)
    {
        Bitmap dst = new Bitmap(size, size, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(dst))
        {
            g.Clear(Color.Transparent);
            g.CompositingMode = CompositingMode.SourceCopy;
            g.CompositingQuality = CompositingQuality.HighQuality;
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.SmoothingMode = SmoothingMode.HighQuality;
            using (ImageAttributes attrs = new ImageAttributes())
            {
                attrs.SetWrapMode(WrapMode.TileFlipXY);
                Rectangle dest = new Rectangle(0, 0, size, size);
                g.DrawImage(source, dest, 0, 0, source.Width, source.Height, GraphicsUnit.Pixel, attrs);
            }
        }
        return dst;
    }

    static byte[] EncodePng(Bitmap bmp)
    {
        using (MemoryStream ms = new MemoryStream())
        {
            bmp.Save(ms, ImageFormat.Png);
            return ms.ToArray();
        }
    }

    static void WriteIco(string path, int[] sizes, List<byte[]> frames)
    {
        using (FileStream fs = new FileStream(path, FileMode.Create, FileAccess.Write))
        using (BinaryWriter bw = new BinaryWriter(fs))
        {
            bw.Write((ushort)0);
            bw.Write((ushort)1);
            bw.Write((ushort)sizes.Length);

            int offset = 6 + 16 * sizes.Length;
            for (int i = 0; i < sizes.Length; i++)
            {
                int size = sizes[i];
                byte dim = size >= 256 ? (byte)0 : (byte)size;
                bw.Write(dim);
                bw.Write(dim);
                bw.Write((byte)0);
                bw.Write((byte)0);
                bw.Write((ushort)1);
                bw.Write((ushort)32);
                bw.Write((uint)frames[i].Length);
                bw.Write((uint)offset);
                offset += frames[i].Length;
            }
            for (int i = 0; i < frames.Count; i++)
            {
                bw.Write(frames[i]);
            }
            bw.Flush();
        }
    }
}
'@

try {
    Add-Type -AssemblyName System.Drawing
    Add-Type -TypeDefinition $builderSource -ReferencedAssemblies 'System.Drawing.dll', 'System.dll'
    [HemogridIconBuilder]::Build($Source, $PngOut, $IcoOut)
    Write-Host "Built icon PNG: $PngOut"
    Write-Host "Built icon ICO: $IcoOut"
    exit 0
}
catch {
    Write-Error ("Icon build failed: " + $_.Exception.Message)
    exit 1
}
