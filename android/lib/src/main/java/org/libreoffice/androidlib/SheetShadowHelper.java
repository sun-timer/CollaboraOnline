package org.libreoffice.androidlib;

import android.graphics.Rect;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;

/** Explicit outside shadow; does not add padding or change sheet height/insets. */
public final class SheetShadowHelper {
    private SheetShadowHelper() {}
    public static void install(View sheet) {
        if (sheet == null || sheet.getTag(R.id.lolib_sheet_shadow_tag) != null) return;
        if (!(sheet.getParent() instanceof ViewGroup)) return;
        ViewGroup parent = (ViewGroup) sheet.getParent();
        RoundedPopupShadow shadow = new RoundedPopupShadow(sheet.getResources(), 12, true);
        int gutter = shadow.gutter();
        Rect last = new Rect();
        boolean[] visible = {true};
        ViewTreeObserver.OnPreDrawListener listener = () -> {
            Rect now = new Rect(sheet.getLeft() - gutter, sheet.getTop() - gutter,
                    sheet.getRight() + gutter, sheet.getBottom() + gutter);
            boolean shown = sheet.isShown();
            if (visible[0] != shown) { shadow.setAlpha(shown ? 255 : 0); visible[0] = shown; }
            if (!now.equals(last)) { shadow.setBounds(now); last.set(now); }
            return true;
        };
        sheet.setTag(R.id.lolib_sheet_shadow_tag, listener);
        parent.getOverlay().add(shadow);
        parent.getViewTreeObserver().addOnPreDrawListener(listener);
        sheet.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            public void onViewAttachedToWindow(View v) {}
            public void onViewDetachedFromWindow(View v) {
                if (parent.getViewTreeObserver().isAlive()) parent.getViewTreeObserver().removeOnPreDrawListener(listener);
                parent.getOverlay().remove(shadow);
                sheet.setTag(R.id.lolib_sheet_shadow_tag, null);
                sheet.removeOnAttachStateChangeListener(this);
            }
        });
    }
}
