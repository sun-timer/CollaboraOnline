package org.libreoffice.androidlib;

import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.Drawable;

/** A centered shadow with an explicit gutter, including on pre-28 hardware canvases. */
public final class RoundedPopupShadow extends Drawable {
    private final int gutter;
    private final boolean shadowOnly;
    private final float radius;
    private final float blur;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    private Bitmap image;

    public RoundedPopupShadow(Resources resources, float radiusDp) {
        this(resources, radiusDp, false);
    }

    public RoundedPopupShadow(Resources resources, float radiusDp, boolean shadowOnly) {
        this.shadowOnly = shadowOnly;
        float density = resources.getDisplayMetrics().density;
        gutter = Math.round(24 * density);
        radius = radiusDp * density;
        blur = 22.35f * density;
    }

    public int gutter() { return gutter; }

    @Override
    protected void onBoundsChange(Rect bounds) {
        if (image != null && image.getWidth() == bounds.width() && image.getHeight() == bounds.height()) return;
        image = null;
        if (bounds.width() <= gutter * 2 || bounds.height() <= gutter * 2) return;
        image = Bitmap.createBitmap(bounds.width(), bounds.height(), Bitmap.Config.ARGB_8888);
        Paint shadow = new Paint(Paint.ANTI_ALIAS_FLAG);
        shadow.setColor(0xFFFFFFFF);
        shadow.setShadowLayer(blur, 0, 0, 0x4D000000);
        android.graphics.Path outline = new android.graphics.Path();
        float bottom = shadowOnly ? 0 : radius;
        outline.addRoundRect(new RectF(gutter, gutter, bounds.width() - gutter, bounds.height() - gutter),
                new float[]{radius, radius, radius, radius, bottom, bottom, bottom, bottom},
                android.graphics.Path.Direction.CW);
        Canvas bitmap = new Canvas(image);
        bitmap.drawPath(outline, shadow);
        if (shadowOnly) {
            Paint clear = new Paint(Paint.ANTI_ALIAS_FLAG);
            clear.setXfermode(new android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.CLEAR));
            bitmap.drawPath(outline, clear);
        }
    }

    @Override public boolean getPadding(Rect padding) { padding.set(gutter, gutter, gutter, gutter); return true; }
    @Override public void draw(Canvas canvas) {
        if (image != null) canvas.drawBitmap(image, getBounds().left, getBounds().top, paint);
    }
    @Override public void setAlpha(int alpha) { paint.setAlpha(alpha); invalidateSelf(); }
    @Override public void setColorFilter(ColorFilter filter) { paint.setColorFilter(filter); invalidateSelf(); }
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
