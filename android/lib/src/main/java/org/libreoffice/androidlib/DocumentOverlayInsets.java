package org.libreoffice.androidlib;

import android.view.View;

/**
 * Resolves bottom reserved space and clamps floating overlays above the document chrome.
 */
public final class DocumentOverlayInsets {

    private DocumentOverlayInsets() {
    }

    /**
     * Vertical space occupied from the parent bottom (bottom toolbar, IME lift, nav inset).
     */
    public static int resolveBottomReservedPx(View parent, View bottomToolbar, int fallbackPx) {
        if (parent != null && bottomToolbar != null && bottomToolbar.getVisibility() == View.VISIBLE) {
            int toolbarTop = bottomToolbar.getTop();
            if (toolbarTop > 0) {
                return Math.max(fallbackPx, parent.getHeight() - toolbarTop);
            }
        }
        return Math.max(0, fallbackPx);
    }

    /** Clamp overlay top edge in parent coordinates. */
    public static float clampTopInParent(float top, float overlayHeight, int parentHeight,
            float marginPx, int bottomReservedPx) {
        float maxTop = parentHeight - bottomReservedPx - overlayHeight - marginPx;
        return Math.max(marginPx, Math.min(top, maxTop));
    }

    /** Clamp overlay top edge when margins are expressed in window coordinates. */
    public static float clampTopInWindow(float top, float overlayHeight, View bottomToolbar,
            float gapPx, float minTopPx) {
        float clamped = top;
        if (bottomToolbar != null && bottomToolbar.getVisibility() == View.VISIBLE) {
            int[] loc = new int[2];
            bottomToolbar.getLocationInWindow(loc);
            float maxBottom = loc[1] - gapPx;
            clamped = Math.min(clamped, maxBottom - overlayHeight);
        }
        return Math.max(minTopPx, clamped);
    }
    /** Installs once, then follows parent-window and keyboard changes without replacing content. */
    public static void trackLandscapePanel(View panel) {
        trackLandscapePanel(panel, false);
    }
    public static void trackLandscapePanel(View panel, boolean centered) {
        if (panel == null || panel.getTag(R.id.document_landscape_panel_controller) instanceof LandscapePanel) return;
        LandscapePanel layout = new LandscapePanel(panel, centered);
        panel.setTag(R.id.document_landscape_panel_controller, layout);
        panel.addOnAttachStateChangeListener(layout);
        if (androidx.core.view.ViewCompat.isAttachedToWindow(panel)) layout.onViewAttachedToWindow(panel);
        panel.post(layout::onGlobalLayout);
    }

    private static final class LandscapePanel implements android.view.ViewTreeObserver.OnGlobalLayoutListener,
            View.OnAttachStateChangeListener {
        private final View panel;
        private final boolean centered;
        LandscapePanel(View panel, boolean centered) { this.panel = panel; this.centered = centered; }
        @Override public void onViewAttachedToWindow(View v) {
            panel.getViewTreeObserver().addOnGlobalLayoutListener(this);
        }
        @Override public void onViewDetachedFromWindow(View v) {
            if (panel.getViewTreeObserver().isAlive()) panel.getViewTreeObserver().removeOnGlobalLayoutListener(this);
        }
        @Override public void onGlobalLayout() {
            if (!panel.isShown() || !BottomSheetAnchorHelper.isLandscape(panel.getContext()) ||
                    !(panel.getParent() instanceof View)) return;
            View parent = (View) panel.getParent();
            if (parent.getWidth() <= 0 || parent.getHeight() <= 0) return;
            androidx.core.view.WindowInsetsCompat insets = androidx.core.view.ViewCompat.getRootWindowInsets(panel);
            androidx.core.graphics.Insets safe = insets == null ? androidx.core.graphics.Insets.NONE :
                    insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars() |
                            androidx.core.view.WindowInsetsCompat.Type.displayCutout());
            int ime = insets == null ? 0 : insets.getInsets(androidx.core.view.WindowInsetsCompat.Type.ime()).bottom;
            float density = panel.getResources().getDisplayMetrics().density;
            int gap = Math.round(12 * density);
            int width = Math.max(1, Math.min(Math.round(375 * density) + panel.getPaddingLeft() + panel.getPaddingRight(),
                    parent.getWidth() - safe.left - safe.right - 2 * gap));
            int top = safe.top + gap;
            int availableHeight = Math.max(1, parent.getHeight() - top - Math.max(safe.bottom, ime) - gap);
            int height = centered ? Math.min(Math.round(313 * density), availableHeight) : availableHeight;
            if (centered) top += (availableHeight - height) / 2;
            int right = centered ? (parent.getWidth() - width) / 2 : safe.right + gap;
            android.view.ViewGroup.LayoutParams raw = panel.getLayoutParams();
            if (raw instanceof androidx.constraintlayout.widget.ConstraintLayout.LayoutParams) {
                androidx.constraintlayout.widget.ConstraintLayout.LayoutParams lp =
                        (androidx.constraintlayout.widget.ConstraintLayout.LayoutParams) raw;
                if (lp.width == width && lp.height == height && lp.topMargin == top && lp.rightMargin == right &&
                        lp.endToEnd == 0 && lp.topToTop == 0 && lp.startToStart == -1) return;
                lp.width = width; lp.height = height;
                lp.startToStart = lp.startToEnd = lp.endToStart = -1;
                lp.leftToLeft = lp.leftToRight = lp.rightToLeft = lp.rightToRight = -1;
                lp.topToBottom = lp.bottomToTop = lp.bottomToBottom = -1;
                lp.endToEnd = lp.topToTop = 0;
                lp.leftMargin = 0; lp.rightMargin = right;
                lp.setMarginStart(0); lp.setMarginEnd(right);
                lp.topMargin = top; lp.bottomMargin = 0;
                lp.horizontalBias = 1; lp.verticalBias = 0;
                panel.setLayoutParams(lp);
            } else if (raw instanceof android.widget.FrameLayout.LayoutParams) {
                android.widget.FrameLayout.LayoutParams lp = (android.widget.FrameLayout.LayoutParams) raw;
                if (lp.width == width && lp.height == height && lp.topMargin == top && lp.rightMargin == right) return;
                lp.width = width; lp.height = height; lp.gravity = android.view.Gravity.TOP | android.view.Gravity.END;
                lp.leftMargin = 0; lp.rightMargin = right; lp.topMargin = top; lp.bottomMargin = 0;
                panel.setLayoutParams(lp);
            }
        }
    }

}
