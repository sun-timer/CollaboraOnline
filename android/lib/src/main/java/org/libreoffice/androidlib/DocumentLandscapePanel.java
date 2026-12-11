package org.libreoffice.androidlib;

import android.graphics.Outline;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.view.ViewTreeObserver;
import android.widget.FrameLayout;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import com.google.android.material.bottomsheet.BottomSheetBehavior;

/** A document sheet keeps its view tree while its usable window changes. */
public final class DocumentLandscapePanel implements ViewTreeObserver.OnGlobalLayoutListener,
        View.OnAttachStateChangeListener {
    private static final ViewOutlineProvider ROUNDED_OUTLINE = new ViewOutlineProvider() {
        @Override public void getOutline(View view, Outline outline) {
            outline.setRoundRect(0, 0, view.getWidth(), view.getHeight(),
                    16 * view.getResources().getDisplayMetrics().density);
        }
    };
    private final FrameLayout sheet;
    private boolean portraitDraggable;
    private boolean landscapeApplied;
    private DocumentLandscapePanel(FrameLayout sheet) {
        this.sheet = sheet;
        portraitDraggable = BottomSheetBehavior.from(sheet).isDraggable();
        sheet.addOnAttachStateChangeListener(this);
        if (ViewCompat.isAttachedToWindow(sheet)) onViewAttachedToWindow(sheet);
    }

    public static void setPresentation(com.google.android.material.bottomsheet.BottomSheetDialog dialog, String presentation) {
        FrameLayout sheet = dialog.findViewById(com.google.android.material.R.id.design_bottom_sheet);
        if (sheet == null) return;
        sheet.setTag(R.id.document_panel_presentation, presentation);
        install(sheet);
    }

    public static void setPortraitDraggable(FrameLayout sheet, boolean draggable) {
        if (sheet == null) return;
        install(sheet);
        ((DocumentLandscapePanel) sheet.getTag(R.id.document_landscape_panel_controller)).portraitDraggable = draggable;
    }

    public static void install(FrameLayout sheet) {
        if (sheet == null) return;
        Object existing = sheet.getTag(R.id.document_landscape_panel_controller);
        if (existing instanceof DocumentLandscapePanel) {
            sheet.post(((DocumentLandscapePanel) existing)::onGlobalLayout);
            return;
        }
        DocumentLandscapePanel controller = new DocumentLandscapePanel(sheet);
        sheet.setTag(R.id.document_landscape_panel_controller, controller);
        sheet.post(controller::onGlobalLayout);
    }

    @Override public void onViewAttachedToWindow(View view) {
        sheet.getViewTreeObserver().addOnGlobalLayoutListener(this);
    }
    @Override public void onViewDetachedFromWindow(View view) {
        if (sheet.getViewTreeObserver().isAlive())
            sheet.getViewTreeObserver().removeOnGlobalLayoutListener(this);
    }

    @Override public void onGlobalLayout() {
        if (!(sheet.getParent() instanceof View)) return;
        View parent = (View) sheet.getParent();
        int width = parent.getWidth(), height = parent.getHeight();
        if (width <= 0 || height <= 0) return;
        BottomSheetBehavior<FrameLayout> behavior = BottomSheetBehavior.from(sheet);
        if (!BottomSheetAnchorHelper.isLandscape(sheet.getContext())) {
            if (landscapeApplied) {
                landscapeApplied = false;
                sheet.setTranslationX(0); sheet.setTranslationY(0);
                sheet.setClipToOutline(false);
                sheet.setOutlineProvider(ViewOutlineProvider.BACKGROUND);
                behavior.setDraggable(portraitDraggable);
                behavior.setMaxWidth(-1);
                ViewGroup.LayoutParams params = sheet.getLayoutParams();
                params.width = ViewGroup.LayoutParams.MATCH_PARENT;
                sheet.setLayoutParams(params);
            }
            return;
        }
        landscapeApplied = true;
        float density = sheet.getResources().getDisplayMetrics().density;
        int gap = Math.round(12 * density);
        WindowInsetsCompat windowInsets = ViewCompat.getRootWindowInsets(sheet);
        Insets safe = windowInsets == null ? Insets.NONE : windowInsets.getInsets(
                WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
        int ime = windowInsets == null ? 0 : windowInsets.getInsets(WindowInsetsCompat.Type.ime()).bottom;
        boolean wide = "wide".equals(sheet.getTag(R.id.document_panel_presentation));
        boolean centered = "center".equals(sheet.getTag(R.id.document_panel_presentation));
        int targetWidth = wide ? Math.max(1, width - safe.left - safe.right) :
                Math.max(1, Math.min(Math.round(375 * density), width - safe.left - safe.right - 2 * gap));
        int targetTop = safe.top + gap;
        int availableHeight = Math.max(1, height - targetTop - Math.max(safe.bottom, ime) - gap);
        int targetHeight = centered ? Math.min(Math.round(313 * density), availableHeight) : availableHeight;
        if (centered) targetTop += (availableHeight - targetHeight) / 2;
        ViewGroup.LayoutParams params = sheet.getLayoutParams();
        boolean changed = params.width != targetWidth || params.height != targetHeight;
        if (changed) {
            params.width = targetWidth; params.height = targetHeight;
            sheet.setLayoutParams(params);
            if (sheet.getChildCount() > 0) {
                View content = sheet.getChildAt(0);
                ViewGroup.LayoutParams childParams = content.getLayoutParams();
                childParams.height = ViewGroup.LayoutParams.MATCH_PARENT;
                content.setLayoutParams(childParams);
            }
        }
        behavior.setMaxWidth(targetWidth);
        behavior.setDraggable(false);
        behavior.setPeekHeight(targetHeight, false);
        behavior.setExpandedOffset(targetTop);
        sheet.setTranslationX((wide ? safe.left : centered ? (width - targetWidth) / 2 : width - safe.right - gap - targetWidth) - sheet.getLeft());
        sheet.setTranslationY(targetTop - sheet.getTop());
        sheet.setClipToOutline(true);
        if (sheet.getOutlineProvider() != ROUNDED_OUTLINE) sheet.setOutlineProvider(ROUNDED_OUTLINE);
        if (changed && sheet.findFocus() != null) {
            View focused = sheet.findFocus();
            focused.post(() -> focused.requestRectangleOnScreen(
                    new android.graphics.Rect(0, 0, focused.getWidth(), focused.getHeight()), true));
        }
    }
}
