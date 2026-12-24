// The KRB-W10-PE opening screen: the glass K with a light pulse running through it, the name and a
// glowing progress bar, about five seconds. Windows PE has no browser or video engine, so every
// frame is drawn here, at the screen's own size. C# 5: Windows PowerShell 5.1 compiles it.
//
// Layout and timing are those of a 958 x 742 stage, scaled to fit the screen. The path of the
// light follows the middle of the glass tube in assets\branding\krb-logo-source.jpg.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace Krb
{
    // Draws the animation into a pixel buffer (0x00RRGGBB, top row first).
    public sealed class SplashRenderer
    {
        public const double Duration = 5.04;   // seconds

        const double StageWidth = 958, StageHeight = 742;
        const double BoxLeft = 264, BoxTop = 104;                    // the K box, stage units (430 x 462)
        const double ImageLeft = 284.12, ImageTop = 269.6;          // logo image pixel at the box corner
        const double ImagePerUnit = 1.05061;                        // logo image pixels per stage unit
        const int Margin = 60;                                      // how far the light spills past the box
        const int LightWidth = 430 + 2 * Margin, LightHeight = 462 + 2 * Margin;
        const int SparkHalf = 64, SparkSize = 2 * SparkHalf + 1;

        // The middle of the glass tube: a closed chain of cubic Bezier curves, in K box units.
        static readonly double[] TubePath = {
            150.1, 340.9,
            146.3, 388.6, 123.9, 406.6, 100.4, 407.0,
            72.9, 407.6, 53.5, 388.1, 58.3, 344.3,
            64.8, 296.4, 93.0, 246.5, 117.4, 199.6,
            139.1, 156.3, 152.9, 108.4, 136.0, 78.5,
            118.8, 51.1, 91.2, 43.7, 72.2, 63.1,
            55.3, 80.4, 51.6, 127.4, 66.7, 173.0,
            82.5, 216.6, 117.6, 222.7, 149.5, 215.2,
            186.1, 208.4, 218.9, 167.3, 251.6, 111.6,
            283.0, 60.6, 320.2, 44.4, 345.9, 54.6,
            371.7, 65.5, 373.2, 95.6, 354.1, 127.3,
            329.4, 156.1, 276.7, 188.7, 270.7, 223.8,
            264.9, 256.9, 303.0, 283.7, 350.0, 323.7,
            379.5, 353.7, 381.0, 384.9, 362.0, 401.9,
            343.1, 416.9, 303.2, 410.4, 272.7, 364.2,
            244.7, 319.4, 220.2, 264.4, 185.7, 270.8,
            159.2, 276.4, 153.2, 302.5, 150.1, 340.9 };

        public readonly int Width, Height;
        public readonly int[] Pixels;
        public readonly Rectangle TubeArea, BarArea;   // the only parts that change between frames
        public bool BarChanged;

        readonly double scale, originX, originY;       // stage to screen
        readonly float[] still;                        // the picture without halo, light and bar
        readonly float[] halo;                         // what the halo adds, over TubeArea
        readonly float[] light = new float[LightWidth * LightHeight * 3];
        readonly float[] cover = new float[LightWidth * LightHeight];
        readonly float[] scratch = new float[LightWidth * LightHeight];
        readonly double[] pointX, pointY;              // the path, one point per unit of length
        readonly double length;
        readonly float[] spark;
        readonly int[] column, row;                    // TubeArea pixels in the light buffer
        readonly float[] columnPart, rowPart;
        int litLeft, litTop, litRight, litBottom;
        bool barDrawn;

        public SplashRenderer(string logoPath, string fontPath, int width, int height)
        {
            Width = width;
            Height = height;
            scale = Math.Min(width / StageWidth, height / StageHeight);
            originX = (width - StageWidth * scale) / 2;
            originY = (height - StageHeight * scale) / 2;

            double barX = BarLeft(), barW = BarWidth(), barY = BarCentre();
            BarArea = Area(barX - .35 * barW - 48 * scale, barY - 48 * scale, barX + 1.35 * barW + 48 * scale, barY + 48 * scale);
            Rectangle tube = Area(X(190), Y(45), X(768), Y(625));
            TubeArea = Rectangle.FromLTRB(tube.Left, tube.Top, tube.Right, Math.Min(tube.Bottom, BarArea.Top));

            still = Background();
            halo = Halo(still);
            AddLogo(logoPath);
            AddText(fontPath);

            double[][] path = SamplePath();
            pointX = path[0];
            pointY = path[1];
            length = path[2][0];
            spark = SparkSprite();

            column = new int[TubeArea.Width];
            columnPart = new float[TubeArea.Width];
            for (int i = 0; i < TubeArea.Width; i++)
            {
                double u = (TubeArea.Left + i + .5 - X(BoxLeft)) / scale + Margin - .5;
                column[i] = (int)Math.Floor(u);
                columnPart[i] = (float)(u - column[i]);
            }
            row = new int[TubeArea.Height];
            rowPart = new float[TubeArea.Height];
            for (int i = 0; i < TubeArea.Height; i++)
            {
                double v = (TubeArea.Top + i + .5 - Y(BoxTop)) / scale + Margin - .5;
                row[i] = (int)Math.Floor(v);
                rowPart[i] = (float)(v - row[i]);
            }

            Pixels = new int[width * height];
            CopyStill(new Rectangle(0, 0, width, height));
        }

        // Draws the frame t seconds after the start into Pixels.
        public void Render(double t)
        {
            double alpha, head, fill, bar;
            Timeline(t, out alpha, out head, out fill, out bar);
            DrawLight(head, alpha);
            DrawTube((float)(.48 + .44 * alpha));
            DrawBar(fill, bar);
        }

        public Bitmap ToBitmap()
        {
            Bitmap bitmap = new Bitmap(Width, Height, PixelFormat.Format32bppRgb);
            BitmapData data = bitmap.LockBits(new Rectangle(0, 0, Width, Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppRgb);
            try { Marshal.Copy(Pixels, 0, data.Scan0, Pixels.Length); }
            finally { bitmap.UnlockBits(data); }
            return bitmap;
        }

        // ------------------------------------------------------------------------------------ timing

        // alpha: strength of the light; head: its place along the path (0 to 1); fill and bar: how
        // full and how visible the progress bar is.
        static void Timeline(double t, out double alpha, out double head, out double fill, out double bar)
        {
            if (t < .18) { alpha = 0; head = 0; }
            else if (t < 2.95)
            {
                head = .66 * EaseInOut((t - .18) / 2.77);
                alpha = Smooth(.18, .42, t) * (1 - .18 * Smooth(2.45, 2.95, t));
            }
            else
            {
                head = .66 + .08 * EaseOut((t - 2.95) / 2.09);
                alpha = .82 * (1 - .62 * Smooth(3.1, 4.95, t));
            }
            double p = Clamp((t - 2.4) / 2.25);
            fill = p < .12 ? .25 * p : .03 + .97 * EaseOut((p - .12) / .88);
            bar = Clamp((t - 2.4) / .18) * (1 - .18 * Smooth(4.65, 5.04, t));
            // Still loading after the end: the bar stays full and the light goes on round the K.
            if (t > Duration)
            {
                double after = t - Duration;
                alpha += .4 * Smooth(0, .8, after);
                head = (head + .32 * (after < .8 ? after * after / 1.6 : after - .4)) % 1;
            }
        }

        // ------------------------------------------------------------------------------------ static

        // Black with a faint blue glow. The added noise dithers the gradients.
        float[] Background()
        {
            float[] picture = new float[Width * Height * 3];
            Random noise = new Random(1);
            for (int y = 0; y < Height; y++)
            {
                double v = ((y + .5 - originY) / scale - .44 * StageHeight) / (.58 * StageHeight);
                for (int x = 0; x < Width; x++)
                {
                    double u = ((x + .5 - originX) / scale - .5 * StageWidth) / (.68 * StageWidth);
                    double t = Math.Sqrt(u * u + v * v);
                    double near = Clamp(t / .5), far = Clamp((t - .5) / .5);
                    double r = t < .5 ? 3.52 + (.56 - 3.52) * near : .56 * (1 - far);
                    double g = t < .5 ? 6.16 + (1.12 - 6.16) * near : 1.12 * (1 - far);
                    double b = t < .5 ? 10.56 + (2.24 - 10.56) * near : 2.24 * (1 - far);
                    float d = (float)noise.NextDouble();
                    int p = (y * Width + x) * 3;
                    picture[p] = (float)r + d;
                    picture[p + 1] = (float)g + d;
                    picture[p + 2] = (float)b + d;
                }
            }
            return picture;
        }

        // The soft halo behind the K, as the amount it adds per unit of its strength. It is very
        // smooth, so it is computed and blurred at a quarter of the screen size.
        float[] Halo(float[] background)
        {
            const int q = 4;
            double sigma = 22 * scale;
            int pad = (int)Math.Ceiling(3 * sigma);
            int gw = (TubeArea.Width + 2 * pad) / q + 2, gh = (TubeArea.Height + 2 * pad) / q + 2;
            float[][] plane = { new float[gw * gh], new float[gw * gh], new float[gw * gh], new float[gw * gh] };
            double boxW = .46 * StageWidth, boxH = .58 * StageHeight;
            double[] stops = { 0, .45, .72 };
            double[][] values = {
                new double[] { 96 * .14, 56 * .05, 0 }, new double[] { 165 * .14, 189 * .05, 0 },
                new double[] { 250 * .14, 248 * .05, 0 }, new double[] { .14, .05, 0 } };
            for (int j = 0; j < gh; j++)
            {
                double hy = (TubeArea.Top - pad + (j + .5) * q - originY) / scale - .45 * StageHeight;
                for (int i = 0; i < gw; i++)
                {
                    double hx = (TubeArea.Left - pad + (i + .5) * q - originX) / scale - .5 * StageWidth;
                    if (Math.Abs(hx) > boxW / 2 || Math.Abs(hy) > boxH / 2) continue;
                    double u = hx / (boxW / Math.Sqrt(2)), v = hy / (boxH / Math.Sqrt(2));
                    double r = Math.Sqrt(u * u + v * v);
                    for (int c = 0; c < 4; c++) plane[c][j * gw + i] = (float)Interpolate(r, stops, values[c]);
                }
            }
            float[] temp = new float[gw * gh];
            for (int c = 0; c < 4; c++) Blur(plane[c], temp, gw, gh, sigma / q);

            float[] result = new float[TubeArea.Width * TubeArea.Height * 3];
            for (int y = 0; y < TubeArea.Height; y++)
            {
                double gy = (y + .5 + pad) / q - .5;
                int j = (int)gy;
                float fy = (float)(gy - j);
                for (int x = 0; x < TubeArea.Width; x++)
                {
                    double gx = (x + .5 + pad) / q - .5;
                    int i = (int)gx;
                    float fx = (float)(gx - i);
                    int a = j * gw + i, p = ((TubeArea.Top + y) * Width + TubeArea.Left + x) * 3, k = (y * TubeArea.Width + x) * 3;
                    float alpha = Bilinear(plane[3], a, gw, fx, fy);
                    for (int c = 0; c < 3; c++) result[k + c] = Bilinear(plane[c], a, gw, fx, fy) - alpha * background[p + c];
                }
            }
            return result;
        }

        // The user's logo image, screen blended, so that its black background disappears.
        void AddLogo(string logoPath)
        {
            double zoom = scale / ImagePerUnit;
            double left = X(BoxLeft) + (260 - ImageLeft) * zoom, top = Y(BoxTop) + (250 - ImageTop) * zoom;
            double right = left + 500 * zoom, bottom = top + 520 * zoom;   // image pixels 260..760, 250..770
            Rectangle area = Rectangle.FromLTRB((int)Math.Floor(left), (int)Math.Floor(top), (int)Math.Ceiling(right), (int)Math.Ceiling(bottom));
            int[] pixels;
            using (Bitmap source = new Bitmap(logoPath))
            using (Bitmap patch = new Bitmap(area.Width, area.Height, PixelFormat.Format32bppArgb))
            {
                using (Graphics g = Graphics.FromImage(patch))
                using (ImageAttributes attributes = new ImageAttributes())
                {
                    g.Clear(Color.Black);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    attributes.SetWrapMode(WrapMode.TileFlipXY);
                    PointF[] corners = {
                        new PointF((float)(left - area.Left), (float)(top - area.Top)),
                        new PointF((float)(right - area.Left), (float)(top - area.Top)),
                        new PointF((float)(left - area.Left), (float)(bottom - area.Top)) };
                    g.DrawImage(source, corners, new RectangleF(260, 250, 500, 520), GraphicsUnit.Pixel, attributes);
                }
                pixels = ReadPixels(patch);
            }
            float[] tone = new float[256];   // contrast 1.06, brightness 1.02
            for (int i = 0; i < 256; i++) tone[i] = (float)Clamp(Clamp((i / 255.0 - .5) * 1.06 + .5) * 1.02);
            for (int y = Math.Max(area.Top, 0); y < Math.Min(area.Bottom, Height); y++)
            {
                for (int x = Math.Max(area.Left, 0); x < Math.Min(area.Right, Width); x++)
                {
                    int colour = pixels[(y - area.Top) * area.Width + x - area.Left];
                    int p = (y * Width + x) * 3;
                    for (int c = 0; c < 3; c++)
                    {
                        float v = tone[(colour >> (16 - 8 * c)) & 255];
                        still[p + c] = v * 255 + (1 - v) * still[p + c];
                        if (TubeArea.Contains(x, y)) halo[((y - TubeArea.Top) * TubeArea.Width + x - TubeArea.Left) * 3 + c] *= 1 - v;
                    }
                }
            }
        }

        // "KRB-W10-PE" in Montserrat with a soft ice-blue glow.
        void AddText(string fontPath)
        {
            const string text = "KRB-W10-PE";
            float size = (float)Math.Max(14, Math.Min(58, .0465 * StageWidth * scale));
            float spacing = .145f * size;
            using (GraphicsPath outline = new GraphicsPath(FillMode.Winding))
            {
                using (PrivateFontCollection fonts = new PrivateFontCollection())
                {
                    fonts.AddFontFile(fontPath);
                    FontFamily family = fonts.Families[0];
                    float[] advance = new float[text.Length];
                    float total = spacing * (text.Length - 1);
                    using (Font font = new Font(family, size, FontStyle.Regular, GraphicsUnit.Pixel))
                    using (Bitmap one = new Bitmap(1, 1))
                    using (Graphics g = Graphics.FromImage(one))
                    {
                        g.TextRenderingHint = TextRenderingHint.AntiAlias;
                        for (int i = 0; i < text.Length; i++)
                        {
                            advance[i] = g.MeasureString(text.Substring(i, 1), font, new PointF(0, 0), StringFormat.GenericTypographic).Width;
                            total += advance[i];
                        }
                    }
                    float x = (float)X(StageWidth / 2) - total / 2;
                    float ascent = size * family.GetCellAscent(FontStyle.Regular) / family.GetEmHeight(FontStyle.Regular);
                    float y = (float)Y(.794 * StageHeight) + .968f * size - ascent;
                    for (int i = 0; i < text.Length; i++)
                    {
                        outline.AddString(text.Substring(i, 1), family, (int)FontStyle.Regular, size, new PointF(x, y), StringFormat.GenericTypographic);
                        x += advance[i] + spacing;
                    }
                }

                RectangleF bounds = outline.GetBounds();
                double pad = 40 * scale;
                Rectangle area = Area(bounds.Left - pad, bounds.Top - pad, bounds.Right + pad, bounds.Bottom + pad);
                int count = area.Width * area.Height;
                float[] letters = new float[count];
                using (Bitmap mask = new Bitmap(area.Width, area.Height, PixelFormat.Format32bppArgb))
                {
                    using (Graphics g = Graphics.FromImage(mask))
                    {
                        g.SmoothingMode = SmoothingMode.AntiAlias;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.TranslateTransform(-area.Left, -area.Top);
                        g.FillPath(Brushes.White, outline);
                    }
                    int[] pixels = ReadPixels(mask);
                    for (int i = 0; i < count; i++) letters[i] = ((pixels[i] >> 24) & 255) / 255f;
                }

                // Two glows, then the letters: premultiplied colour and alpha.
                float[] colour = new float[count * 3];
                float[] alpha = new float[count];
                float[] glow = (float[])letters.Clone();
                Blur(glow, new float[count], area.Width, area.Height, 11 * scale);
                Over(colour, alpha, glow, .30f, 56, 189, 248);
                glow = (float[])letters.Clone();
                Blur(glow, new float[count], area.Width, area.Height, 4 * scale);
                Over(colour, alpha, glow, .55f, 186, 230, 253);
                Over(colour, alpha, letters, 1f, 244, 247, 251);

                for (int y = area.Top; y < area.Bottom; y++)
                {
                    for (int x = area.Left; x < area.Right; x++)
                    {
                        int i = (y - area.Top) * area.Width + x - area.Left, p = (y * Width + x) * 3;
                        for (int c = 0; c < 3; c++)
                        {
                            still[p + c] = colour[i * 3 + c] + (1 - alpha[i]) * still[p + c];
                            if (TubeArea.Contains(x, y)) halo[((y - TubeArea.Top) * TubeArea.Width + x - TubeArea.Left) * 3 + c] *= 1 - alpha[i];
                        }
                    }
                }
            }
        }

        static void Over(float[] colour, float[] alpha, float[] coverage, float strength, float r, float g, float b)
        {
            for (int i = 0; i < alpha.Length; i++)
            {
                float a = coverage[i] * strength;
                colour[i * 3] = r * a + colour[i * 3] * (1 - a);
                colour[i * 3 + 1] = g * a + colour[i * 3 + 1] * (1 - a);
                colour[i * 3 + 2] = b * a + colour[i * 3 + 2] * (1 - a);
                alpha[i] = a + alpha[i] * (1 - a);
            }
        }

        // Points along the path, evenly spaced: x, y and the total length.
        static double[][] SamplePath()
        {
            List<double> xs = new List<double>(), ys = new List<double>(), along = new List<double>();
            double x0 = TubePath[0], y0 = TubePath[1];
            xs.Add(x0); ys.Add(y0); along.Add(0);
            for (int s = 2; s + 5 < TubePath.Length; s += 6)
            {
                for (int k = 1; k <= 200; k++)
                {
                    double t = k / 200.0, u = 1 - t;
                    double x = u * u * u * x0 + 3 * u * u * t * TubePath[s] + 3 * u * t * t * TubePath[s + 2] + t * t * t * TubePath[s + 4];
                    double y = u * u * u * y0 + 3 * u * u * t * TubePath[s + 1] + 3 * u * t * t * TubePath[s + 3] + t * t * t * TubePath[s + 5];
                    double dx = x - xs[xs.Count - 1], dy = y - ys[ys.Count - 1];
                    along.Add(along[along.Count - 1] + Math.Sqrt(dx * dx + dy * dy));
                    xs.Add(x); ys.Add(y);
                }
                x0 = TubePath[s + 4];
                y0 = TubePath[s + 5];
            }
            double total = along[along.Count - 1];
            int count = (int)total;
            double[] px = new double[count], py = new double[count];
            for (int i = 0, j = 0; i < count; i++)
            {
                double at = i * total / count;
                while (along[j + 1] < at) j++;
                double f = (at - along[j]) / Math.Max(along[j + 1] - along[j], 1e-9);
                px[i] = xs[j] + f * (xs[j + 1] - xs[j]);
                py[i] = ys[j] + f * (ys[j + 1] - ys[j]);
            }
            return new double[][] { px, py, new double[] { total } };
        }

        // The spark at the head of the light: white, fading through blue.
        static float[] SparkSprite()
        {
            int count = SparkSize * SparkSize;
            float[][] plane = { new float[count], new float[count], new float[count] };
            double[] stops = { 0, .30, .70 };
            double[][] values = { new double[] { 255, 56 * .3, 0 }, new double[] { 255, 189 * .3, 0 }, new double[] { 255, 248 * .3, 0 } };
            double rx = .24 * 430 / Math.Sqrt(2), ry = .22 * 462 / Math.Sqrt(2);
            for (int y = 0; y < SparkSize; y++)
            {
                for (int x = 0; x < SparkSize; x++)
                {
                    double u = (x - SparkHalf) / rx, v = (y - SparkHalf) / ry;
                    double r = Math.Sqrt(u * u + v * v);
                    for (int c = 0; c < 3; c++) plane[c][y * SparkSize + x] = (float)Interpolate(r, stops, values[c]);
                }
            }
            float[] temp = new float[count];
            float[] sprite = new float[count * 3];
            for (int c = 0; c < 3; c++)
            {
                Blur(plane[c], temp, SparkSize, SparkSize, 4);
                for (int i = 0; i < count; i++) sprite[i * 3 + c] = plane[c][i];
            }
            return sprite;
        }

        // ----------------------------------------------------------------------------------- frames

        // The light in the tube, at the path's own resolution: three blurred dashes and a spark.
        void DrawLight(double head, double alpha)
        {
            Array.Clear(light, 0, light.Length);
            litLeft = LightWidth; litTop = LightHeight; litRight = 0; litBottom = 0;
            if (alpha <= 0) return;
            double centre = head * length;
            AddDash(centre, .14 * length, 26, 14, 56, 189, 248, (float)(.92 * alpha));
            AddDash(centre, .105 * length, 14, 6, 147, 213, 255, (float)(.95 * alpha));
            AddDash(centre, .068 * length, 6.5, 2.2, 255, 255, 255, (float)alpha);
            AddSpark(centre, (float)(.72 * alpha));
        }

        void AddDash(double centre, double dash, double width, double sigma, float r, float g, float b, float alpha)
        {
            int n = pointX.Length;
            double step = length / n;
            int first = (int)Math.Floor((centre - dash / 2) / step), last = (int)Math.Ceiling((centre + dash / 2) / step);
            double radius = width / 2 + 1.5;
            double minX = double.MaxValue, minY = double.MaxValue, maxX = double.MinValue, maxY = double.MinValue;
            for (int i = first; i <= last; i++)
            {
                int j = ((i % n) + n) % n;
                minX = Math.Min(minX, pointX[j]); maxX = Math.Max(maxX, pointX[j]);
                minY = Math.Min(minY, pointY[j]); maxY = Math.Max(maxY, pointY[j]);
            }
            int pad = (int)Math.Ceiling(radius + 3 * sigma) + 2;
            int left = Math.Max(0, (int)(minX + Margin) - pad), right = Math.Min(LightWidth, (int)(maxX + Margin) + pad + 1);
            int top = Math.Max(0, (int)(minY + Margin) - pad), bottom = Math.Min(LightHeight, (int)(maxY + Margin) + pad + 1);
            int w = right - left, h = bottom - top;
            Array.Clear(cover, 0, w * h);
            for (int i = first; i <= last; i++)
            {
                int j = ((i % n) + n) % n;
                double px = pointX[j] + Margin - left, py = pointY[j] + Margin - top;
                int x1 = Math.Max(0, (int)(px - radius)), x2 = Math.Min(w, (int)(px + radius) + 2);
                int y1 = Math.Max(0, (int)(py - radius)), y2 = Math.Min(h, (int)(py + radius) + 2);
                for (int y = y1; y < y2; y++)
                {
                    double dy = y + .5 - py;
                    for (int x = x1; x < x2; x++)
                    {
                        double dx = x + .5 - px;
                        float c = (float)(width / 2 + .5 - Math.Sqrt(dx * dx + dy * dy));
                        if (c > 1) c = 1;
                        if (c > cover[y * w + x]) cover[y * w + x] = c;
                    }
                }
            }
            Blur(cover, scratch, w, h, sigma);
            for (int y = 0; y < h; y++)
            {
                for (int x = 0; x < w; x++)
                {
                    float v = cover[y * w + x] * alpha;
                    if (v <= 0) continue;
                    int p = ((y + top) * LightWidth + x + left) * 3;
                    light[p] += r * v - light[p] * r * v / 255;
                    light[p + 1] += g * v - light[p + 1] * g * v / 255;
                    light[p + 2] += b * v - light[p + 2] * b * v / 255;
                }
            }
            Lit(left, top, right, bottom);
        }

        void AddSpark(double centre, float alpha)
        {
            int n = pointX.Length;
            int j = (int)Math.Round(centre / length * n) % n;
            double cx = pointX[j] + Margin, cy = pointY[j] + Margin;
            int left = Math.Max(0, (int)Math.Floor(cx - SparkHalf)), right = Math.Min(LightWidth, (int)Math.Ceiling(cx + SparkHalf));
            int top = Math.Max(0, (int)Math.Floor(cy - SparkHalf)), bottom = Math.Min(LightHeight, (int)Math.Ceiling(cy + SparkHalf));
            for (int y = top; y < bottom; y++)
            {
                double v = y - cy + SparkHalf;
                if (v < 0 || v >= SparkSize - 1) continue;
                int sy = (int)v;
                for (int x = left; x < right; x++)
                {
                    double u = x - cx + SparkHalf;
                    if (u < 0 || u >= SparkSize - 1) continue;
                    int sx = (int)u;
                    int a = (sy * SparkSize + sx) * 3, p = (y * LightWidth + x) * 3;
                    float fx = (float)(u - sx), fy = (float)(v - sy);
                    for (int c = 0; c < 3; c++)
                    {
                        float upper = spark[a + c] + (spark[a + c + 3] - spark[a + c]) * fx;
                        float lower = spark[a + c + SparkSize * 3] + (spark[a + c + SparkSize * 3 + 3] - spark[a + c + SparkSize * 3]) * fx;
                        float add = (upper + (lower - upper) * fy) * alpha;
                        light[p + c] += add - light[p + c] * add / 255;
                    }
                }
            }
            Lit(left, top, right, bottom);
        }

        void Lit(int left, int top, int right, int bottom)
        {
            litLeft = Math.Min(litLeft, left); litTop = Math.Min(litTop, top);
            litRight = Math.Max(litRight, right); litBottom = Math.Max(litBottom, bottom);
        }

        // Still picture + halo, with the light screen blended on top.
        void DrawTube(float strength)
        {
            int k = 0;
            for (int y = TubeArea.Top; y < TubeArea.Bottom; y++)
            {
                int v = row[y - TubeArea.Top];
                float fy = rowPart[y - TubeArea.Top];
                bool litRow = v >= 0 && v < LightHeight - 1 && v + 1 >= litTop && v < litBottom;
                for (int x = TubeArea.Left; x < TubeArea.Right; x++, k += 3)
                {
                    int i = y * Width + x, p = i * 3;
                    float r = still[p] + strength * halo[k];
                    float g = still[p + 1] + strength * halo[k + 1];
                    float b = still[p + 2] + strength * halo[k + 2];
                    if (litRow)
                    {
                        int u = column[x - TubeArea.Left];
                        if (u >= 0 && u < LightWidth - 1 && u + 1 >= litLeft && u < litRight)
                        {
                            float fx = columnPart[x - TubeArea.Left];
                            int a = (v * LightWidth + u) * 3;
                            r += (255 - r) * Sample(a, fx, fy) / 255;
                            g += (255 - g) * Sample(a + 1, fx, fy) / 255;
                            b += (255 - b) * Sample(a + 2, fx, fy) / 255;
                        }
                    }
                    Pixels[i] = Pack(r, g, b);
                }
            }
        }

        float Sample(int a, float fx, float fy)
        {
            float upper = light[a] + (light[a + 3] - light[a]) * fx;
            float lower = light[a + LightWidth * 3] + (light[a + LightWidth * 3 + 3] - light[a + LightWidth * 3]) * fx;
            return upper + (lower - upper) * fy;
        }

        double BarLeft() { return X(.29436 * StageWidth); }
        double BarWidth() { return .42275 * StageWidth * scale; }
        double BarCentre() { return Y((.892 + .031 / 2) * StageHeight); }

        // The progress bar: a thin line, the glowing fill and a flare at its leading edge.
        void DrawBar(double fill, double visible)
        {
            BarChanged = false;
            if (visible <= 0)
            {
                if (barDrawn) { CopyStill(BarArea); barDrawn = false; BarChanged = true; }
                return;
            }
            barDrawn = true;
            BarChanged = true;
            double left = BarLeft(), width = BarWidth(), centre = BarCentre();
            double thickness = Math.Max(2.5, Math.Min(7, .0055 * StageWidth * scale));
            double radius = thickness / 2, right = left + fill * width, flare = .11 * width;
            bool filled = right - left > .5;
            float group = (float)visible;

            double[] sigma = { 16 * scale, 8 * scale, 3 * scale };
            int count = BarArea.Width;
            float[] line = new float[count];
            float[][] across = { new float[count], new float[count], new float[count] };
            double[] cap = new double[count];
            float[][] paint = { new float[count], new float[count], new float[count] };
            double[] gradientStops = { 0, .35, 1 };
            double[][] gradient = { new double[] { 0xb8, 0xe7, 0xff }, new double[] { 0xdc, 0xf4, 0xff }, new double[] { 0xff, 0xff, 0xff } };
            for (int i = 0; i < count; i++)
            {
                double x = BarArea.Left + i + .5;
                double along = (x - (left - .35 * width)) / (1.7 * width);
                line[i] = along > 0 && along < 1 ? (float)(.55 * (1 - Math.Abs(2 * along - 1))) : 0;
                if (!filled) continue;
                for (int k = 0; k < 3; k++) across[k][i] = (float)Edges(x, left, right, sigma[k]);
                cap[i] = Math.Max(left + radius, Math.Min(x, Math.Max(right - radius, left + radius)));
                for (int c = 0; c < 3; c++) paint[c][i] = (float)Interpolate(Clamp((x - left) / (right - left)), gradientStops, gradient[c]);
            }

            double[] flareStops = { 0, .16, .42, 1 };
            double[] flareAlpha = { 1, .85, .40, 0 };
            double[] flareRed = { 255, 255, 56, 56 }, flareGreen = { 255, 255, 162, 162 };
            double[] lensStops = { 0, .4, 1 };
            double[] lensAlpha = { .85, .35, 0 };
            double[] lensRed = { 255, 125, 125 }, lensGreen = { 255, 211, 211 }, lensBlue = { 255, 252, 252 };

            for (int y = BarArea.Top; y < BarArea.Bottom; y++)
            {
                double py = y + .5, off = py - centre;
                float thin = (float)Clamp(scale - Math.Abs(off) + .5);
                float wide = 0, middle = 0, narrow = 0;
                if (filled)
                {
                    wide = (float)(.42 * Edges(py, centre - radius, centre + radius, sigma[0]));
                    middle = (float)(.72 * Edges(py, centre - radius, centre + radius, sigma[1]));
                    narrow = (float)(.85 * Edges(py, centre - radius, centre + radius, sigma[2]));
                }
                for (int x = BarArea.Left; x < BarArea.Right; x++)
                {
                    int n = x - BarArea.Left, i = y * Width + x, p = i * 3;
                    float r = still[p], g = still[p + 1], b = still[p + 2];
                    Blend(ref r, ref g, ref b, 125, 211, 252, line[n] * thin);
                    if (filled)
                    {
                        Blend(ref r, ref g, ref b, 37, 130, 255, across[0][n] * wide);
                        Blend(ref r, ref g, ref b, 96, 178, 255, across[1][n] * middle);
                        Blend(ref r, ref g, ref b, 255, 255, 255, across[2][n] * narrow);
                        double dx = x + .5 - cap[n];
                        float inside = (float)Clamp(radius - Math.Sqrt(dx * dx + off * off) + .5);
                        if (inside > 0) Blend(ref r, ref g, ref b, paint[0][n], paint[1][n], paint[2][n], inside);
                    }
                    double fx = x + .5 - right;
                    if (fill > 0 && Math.Abs(fx) < 1.7 * flare && Math.Abs(off) < flare / 2)
                    {
                        double d = Math.Sqrt(fx * fx + off * off) / (flare / 2);
                        if (d < 1) Blend(ref r, ref g, ref b, (float)Interpolate(d, flareStops, flareRed), (float)Interpolate(d, flareStops, flareGreen), 255, (float)Interpolate(d, flareStops, flareAlpha));
                        double u = fx / (1.7 * flare), v = off / (.11 * flare);
                        double e = Math.Sqrt(u * u + v * v);
                        if (e < 1) Blend(ref r, ref g, ref b, (float)Interpolate(e, lensStops, lensRed), (float)Interpolate(e, lensStops, lensGreen), (float)Interpolate(e, lensStops, lensBlue), (float)Interpolate(e, lensStops, lensAlpha));
                    }
                    Pixels[i] = Pack(still[p] + (r - still[p]) * group, still[p + 1] + (g - still[p + 1]) * group, still[p + 2] + (b - still[p + 2]) * group);
                }
            }
        }

        static void Blend(ref float r, ref float g, ref float b, float red, float green, float blue, float alpha)
        {
            r += (red - r) * alpha;
            g += (green - g) * alpha;
            b += (blue - b) * alpha;
        }

        void CopyStill(Rectangle area)
        {
            for (int y = area.Top; y < area.Bottom; y++)
                for (int x = area.Left; x < area.Right; x++)
                {
                    int i = y * Width + x, p = i * 3;
                    Pixels[i] = Pack(still[p], still[p + 1], still[p + 2]);
                }
        }

        // ------------------------------------------------------------------------------------ maths

        double X(double stage) { return originX + stage * scale; }
        double Y(double stage) { return originY + stage * scale; }

        Rectangle Area(double left, double top, double right, double bottom)
        {
            return Rectangle.FromLTRB(Math.Max(0, (int)Math.Floor(left)), Math.Max(0, (int)Math.Floor(top)),
                Math.Min(Width, (int)Math.Ceiling(right)), Math.Min(Height, (int)Math.Ceiling(bottom)));
        }

        static int Pack(float r, float g, float b)
        {
            int red = r >= 255 ? 255 : (int)r, green = g >= 255 ? 255 : (int)g, blue = b >= 255 ? 255 : (int)b;
            return (red << 16) | (green << 8) | blue;
        }

        static int[] ReadPixels(Bitmap bitmap)
        {
            int[] pixels = new int[bitmap.Width * bitmap.Height];
            BitmapData data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try { Marshal.Copy(data.Scan0, pixels, 0, pixels.Length); }
            finally { bitmap.UnlockBits(data); }
            return pixels;
        }

        static double Clamp(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
        static double Smooth(double a, double b, double x) { double t = Clamp((x - a) / (b - a)); return t * t * (3 - 2 * t); }
        static double EaseOut(double x) { double u = 1 - Clamp(x); return 1 - u * u * u; }
        static double EaseInOut(double x)
        {
            x = Clamp(x);
            return x < .5 ? 2 * x * x : 1 - (-2 * x + 2) * (-2 * x + 2) / 2;
        }

        // Piecewise linear, flat outside the stops.
        static double Interpolate(double x, double[] stops, double[] values)
        {
            if (x <= stops[0]) return values[0];
            for (int i = 1; i < stops.Length; i++)
                if (x <= stops[i]) return values[i - 1] + (values[i] - values[i - 1]) * (x - stops[i - 1]) / (stops[i] - stops[i - 1]);
            return values[values.Length - 1];
        }

        // A rectangle's edge pair after a Gaussian blur, along one axis.
        static double Edges(double x, double from, double to, double sigma)
        {
            double s = sigma * Math.Sqrt(2);
            return .5 * (Erf((x - from) / s) - Erf((x - to) / s));
        }

        static double Erf(double x)
        {
            double z = Math.Abs(x), t = 1 / (1 + .3275911 * z);
            double y = 1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - .284496736) * t + .254829592) * t * Math.Exp(-z * z);
            return x < 0 ? -y : y;
        }

        static float Bilinear(float[] plane, int a, int width, float fx, float fy)
        {
            float upper = plane[a] + (plane[a + 1] - plane[a]) * fx;
            float lower = plane[a + width] + (plane[a + width + 1] - plane[a + width]) * fx;
            return upper + (lower - upper) * fy;
        }

        // Gaussian blur, approximated by three box blurs (as browsers do). Zero outside.
        static void Blur(float[] data, float[] temp, int width, int height, double sigma)
        {
            if (sigma <= 0 || width < 1 || height < 1) return;
            int small = (int)Math.Floor(Math.Sqrt(4 * sigma * sigma + 1));
            if (small % 2 == 0) small--;
            int smaller = (int)Math.Round((12 * sigma * sigma - 3 * small * small - 12 * small - 9) / (-4.0 * small - 4));
            float[] sums = new float[width];
            for (int pass = 0; pass < 3; pass++)
            {
                int size = pass < smaller ? small : small + 2, radius = (size - 1) / 2;
                float share = 1f / size;
                for (int y = 0; y < height; y++)
                {
                    int start = y * width;
                    float sum = 0;
                    for (int x = 0; x <= radius && x < width; x++) sum += data[start + x];
                    for (int x = 0; x < width; x++)
                    {
                        temp[start + x] = sum * share;
                        if (x + radius + 1 < width) sum += data[start + x + radius + 1];
                        if (x - radius >= 0) sum -= data[start + x - radius];
                    }
                }
                Array.Clear(sums, 0, width);
                for (int y = 0; y <= radius && y < height; y++)
                    for (int x = 0; x < width; x++) sums[x] += temp[y * width + x];
                for (int y = 0; y < height; y++)
                {
                    for (int x = 0; x < width; x++) data[y * width + x] = sums[x] * share;
                    if (y + radius + 1 < height) for (int x = 0; x < width; x++) sums[x] += temp[(y + radius + 1) * width + x];
                    if (y - radius >= 0) for (int x = 0; x < width; x++) sums[x] -= temp[(y - radius) * width + x];
                }
            }
        }
    }

    // Shows the animation full screen on its own thread, so the installer loads meanwhile. It plays
    // at least once, unless a key or a click skips it, and goes on until the installer is ready.
    public sealed class SplashWindow
    {
        readonly string logo, font;
        readonly ManualResetEvent done = new ManualResetEvent(false);
        Thread thread;
        volatile bool ready, skip, closing;

        // Read after Finish().
        public int Frames;
        public double Seconds, DrawMilliseconds;
        public bool Skipped, HadKeyboard;
        public string Error;

        public SplashWindow(string logoPath, string fontPath)
        {
            logo = logoPath;
            font = fontPath;
        }

        public void Show(Rectangle bounds, bool topMost)
        {
            thread = new Thread(delegate() { Run(bounds, topMost); });
            thread.SetApartmentState(ApartmentState.STA);
            thread.IsBackground = true;
            thread.Start();
        }

        // Says that the installer is ready and waits until the animation is over.
        public bool Finish(int timeoutMilliseconds)
        {
            ready = true;
            return done.WaitOne(timeoutMilliseconds);
        }

        // Closes the window. This thread keeps handling messages meanwhile: the closing window may
        // hand the focus to one of its windows.
        public void Close()
        {
            ready = true;
            closing = true;
            Stopwatch waited = Stopwatch.StartNew();
            while (thread != null && !thread.Join(10) && waited.ElapsedMilliseconds < 5000) Application.DoEvents();
        }

        void Run(Rectangle bounds, bool topMost)
        {
            GCHandle pin = new GCHandle();
            try
            {
                using (SplashForm form = new SplashForm())
                using (System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer())
                {
                    form.Bounds = bounds;
                    form.TopMost = topMost;
                    SplashRenderer renderer = null;
                    Stopwatch watch = new Stopwatch();
                    double last = -1;
                    form.Paint += delegate(object sender, PaintEventArgs e)
                    {
                        try
                        {
                            if (!pin.IsAllocated) e.Graphics.Clear(Color.Black);
                            else Blit(e.Graphics, renderer, pin, new Rectangle(0, 0, renderer.Width, renderer.Height));
                        }
                        catch (Exception exception) { Error = exception.ToString(); }
                    };
                    form.KeyUp += delegate { skip = true; };
                    form.MouseUp += delegate { skip = true; };
                    form.FormClosing += delegate(object sender, FormClosingEventArgs e)
                    {
                        if (!closing) { e.Cancel = true; skip = true; }
                    };
                    form.Show();
                    form.Refresh();
                    TakeKeyboard(form, topMost);
                    Cursor.Hide();

                    renderer = new SplashRenderer(logo, font, form.ClientSize.Width, form.ClientSize.Height);
                    pin = GCHandle.Alloc(renderer.Pixels, GCHandleType.Pinned);
                    renderer.Render(0);
                    form.Refresh();

                    timer.Interval = 10;
                    timer.Tick += delegate
                    {
                        try
                        {
                            if (closing) { form.Close(); return; }
                            if (done.WaitOne(0)) return;
                            double elapsed = watch.Elapsed.TotalSeconds;
                            bool over = ready && (skip || elapsed >= SplashRenderer.Duration);
                            if (!over && elapsed - last < .03) return;
                            if (!over || !skip)
                            {
                                Stopwatch draw = Stopwatch.StartNew();
                                renderer.Render(elapsed);
                                using (Graphics g = form.CreateGraphics())
                                {
                                    Blit(g, renderer, pin, renderer.TubeArea);
                                    if (renderer.BarChanged) Blit(g, renderer, pin, renderer.BarArea);
                                }
                                DrawMilliseconds += (draw.Elapsed.TotalMilliseconds - DrawMilliseconds) / ++Frames;
                                last = elapsed;
                            }
                            if (over)
                            {
                                Seconds = elapsed;
                                Skipped = skip;
                                done.Set();
                            }
                        }
                        catch (Exception exception)
                        {
                            Error = exception.ToString();
                            closing = true;
                            form.Close();
                        }
                    };
                    watch.Start();
                    timer.Start();
                    Application.Run(form);
                    Cursor.Show();
                }
            }
            catch (Exception exception)
            {
                Error = exception.ToString();
            }
            finally
            {
                if (pin.IsAllocated) pin.Free();
                done.Set();
            }
        }

        // So that a key can skip the animation. In Windows PE a new window does not always get the
        // keyboard; restoring a minimised one does.
        void TakeKeyboard(Form form, bool fullScreen)
        {
            SetForegroundWindow(form.Handle);
            form.Activate();
            if (fullScreen && GetForegroundWindow() != form.Handle)
            {
                ShowWindow(form.Handle, 6);   // minimise
                ShowWindow(form.Handle, 9);   // restore
                SetForegroundWindow(form.Handle);
            }
            HadKeyboard = GetForegroundWindow() == form.Handle;
        }

        // Copies part of the pixel buffer to the window.
        static void Blit(Graphics graphics, SplashRenderer renderer, GCHandle pin, Rectangle area)
        {
            if (area.Width <= 0 || area.Height <= 0) return;
            BitmapHeader header = new BitmapHeader();
            header.Size = 40;
            header.Width = renderer.Width;
            header.Height = -area.Height;   // top row first
            header.Planes = 1;
            header.BitCount = 32;
            IntPtr rows = new IntPtr(pin.AddrOfPinnedObject().ToInt64() + (long)area.Top * renderer.Width * 4);
            IntPtr hdc = graphics.GetHdc();
            try { SetDIBitsToDevice(hdc, area.Left, area.Top, area.Width, area.Height, area.Left, 0, 0, area.Height, rows, ref header, 0); }
            finally { graphics.ReleaseHdc(hdc); }
        }

        [StructLayout(LayoutKind.Sequential)]
        struct BitmapHeader
        {
            public int Size, Width, Height;
            public short Planes, BitCount;
            public int Compression, SizeImage, XPelsPerMeter, YPelsPerMeter, ClrUsed, ClrImportant;
        }

        [DllImport("gdi32.dll")]
        static extern int SetDIBitsToDevice(IntPtr hdc, int xDest, int yDest, int width, int height, int xSrc, int ySrc,
            int startScan, int scanLines, IntPtr bits, ref BitmapHeader info, int usage);

        [DllImport("user32.dll")]
        static extern bool SetForegroundWindow(IntPtr window);

        [DllImport("user32.dll")]
        static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        static extern bool ShowWindow(IntPtr window, int command);
    }

    sealed class SplashForm : Form
    {
        public SplashForm()
        {
            Text = "KRB-W10-PE";
            AccessibleName = "KRB-W10-PE";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            AutoScaleMode = AutoScaleMode.None;
            BackColor = Color.Black;
            ShowInTaskbar = false;
            KeyPreview = true;
            SetStyle(ControlStyles.Opaque | ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint, true);
        }
    }
}
