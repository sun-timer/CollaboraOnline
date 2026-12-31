package org.libreoffice.androidapp.ui;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;

import org.libreoffice.androidapp.R;

/** Responsive cold-start artwork from Figma 546:28044 and 692:29587. */
final class WelcomeDrawable extends Drawable {
    private final Bitmap artwork;
    private final Bitmap logo;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    private final Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint featherPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint label = new Paint(Paint.ANTI_ALIAS_FLAG);

    WelcomeDrawable(Context context) {
        artwork = BitmapFactory.decodeResource(context.getResources(), R.drawable.welcome_full_figma);
        logo = BitmapFactory.decodeResource(context.getResources(), R.drawable.lolib_img_welcome_brand);
        label.setColor(0xFF101010);
        label.setTextAlign(Paint.Align.CENTER);
        featherPaint.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.DST_IN));
    }

    @Override
    public void draw(Canvas canvas) {
        Rect bounds = getBounds();
        if (bounds.isEmpty() || artwork == null || logo == null) return;

        if (bounds.width() > bounds.height()) {
            // Landscape tablet: fill the entire window with the first-version soft light-blue
            // gradient (matching welcome_full_figma's edges, no stretching/ripple and no dark
            // system letterbox bars) and blend the centered artwork seamlessly into it.
            bgPaint.setShader(new LinearGradient(
                    bounds.left, bounds.top, bounds.right, bounds.bottom,
                    new int[] {0xFFE1F2FF, 0xFFC9DFFF, 0xFFBBD8FE},
                    new float[] {0f, 0.52f, 1f},
                    Shader.TileMode.CLAMP));
            canvas.drawRect(bounds, bgPaint);

            float scale = bounds.height() / (float) artwork.getHeight();
            float width = artwork.getWidth() * scale;
            float height = bounds.height();
            float left = bounds.exactCenterX() - width / 2f;
            RectF dst = new RectF(left, bounds.top, left + width, bounds.top + height);

            int saved = canvas.saveLayer(dst, null);
            canvas.drawBitmap(artwork, null, dst, paint);
            featherPaint.setShader(new LinearGradient(
                    dst.left, 0f, dst.right, 0f,
                    new int[] {0x00FFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0x00FFFFFF},
                    new float[] {0f, 0.14f, 0.86f, 1f},
                    Shader.TileMode.CLAMP));
            canvas.drawRect(dst, featherPaint);
            canvas.restoreToCount(saved);
        } else {
            // Portrait phone: fill the whole window at the original aspect ratio.
            float scale = Math.max(bounds.width() / (float) artwork.getWidth(),
                    bounds.height() / (float) artwork.getHeight());
            float width = artwork.getWidth() * scale;
            float height = artwork.getHeight() * scale;
            float left = bounds.exactCenterX() - width / 2;
            float top = bounds.top + (bounds.height() - height) * 0.24f;
            canvas.drawBitmap(artwork, null, new RectF(left, top, left + width, top + height), paint);
        }

        float unit = Math.min(bounds.width() / 375f, bounds.height() / 812f);
        float logoSize = 60 * unit;
        label.setTextSize(12 * unit);
        float labelBaseline = bounds.bottom - 16 * unit - label.descent();
        float logoBottom = labelBaseline + label.ascent() - 12 * unit;
        float logoTop = logoBottom - logoSize;
        float logoLeft = bounds.exactCenterX() - logoSize / 2;
        canvas.drawBitmap(logo, null, new RectF(logoLeft, logoTop, logoLeft + logoSize, logoBottom), paint);
        canvas.drawText("AI Office｜智启办公，高效随行", bounds.exactCenterX(), labelBaseline, label);
    }

    @Override public void setAlpha(int alpha) { paint.setAlpha(alpha); label.setAlpha(alpha); invalidateSelf(); }
    @Override public void setColorFilter(ColorFilter filter) { paint.setColorFilter(filter); invalidateSelf(); }
    @Override public int getOpacity() { return PixelFormat.OPAQUE; }
}
