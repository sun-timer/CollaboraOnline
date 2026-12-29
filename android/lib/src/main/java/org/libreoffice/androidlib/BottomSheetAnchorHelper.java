package org.libreoffice.androidlib;

import android.content.Context;
import android.content.res.Configuration;
import android.util.DisplayMetrics;
import android.util.Log;
import android.view.Gravity;
import android.view.ViewOutlineProvider;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.FrameLayout;

import androidx.coordinatorlayout.widget.CoordinatorLayout;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;

import com.google.android.material.bottomsheet.BottomSheetBehavior;
import com.google.android.material.bottomsheet.BottomSheetDialog;

import java.util.WeakHashMap;

/**
 * Anchors {@link BottomSheetDialog} to the visible screen bottom in landscape.
 * Without {@code expandedOffset} + {@code Gravity.NO_GRAVITY}, sheets stick to an oversized
 * coordinator parent and only a sliver remains visible on short landscape screens.
 */
public final class BottomSheetAnchorHelper {
    private static final String TAG = "BottomSheetAnchor";
    /** Edit-mode 功能 sheet cap. Shorter tabs stay content-sized; 常用 stops at half the screen. */
    public static final float FUNCTION_PANEL_HEIGHT_RATIO = 0.5f;
    /** Figma 125:12715 预览态功能弹窗 696px ≈ 42.9% 屏高（内容自适应，此为上限）。 */
    public static final float PREVIEW_FUNCTION_PANEL_HEIGHT_RATIO = 696f / 1624f;

    private static final WeakHashMap<BottomSheetDialog, Integer> sAppliedHeights = new WeakHashMap<>();

    /** Re-anchor after activity IME dismisses when a sheet opens over the keyboard. */
    private static final long SHEET_IME_SETTLE_MS = 200L;

    private BottomSheetAnchorHelper() {
    }

    public static final class Options {
        public boolean functionPanel;
        public boolean draggable = true;
        public boolean hideable = true;
        public boolean skipCollapsed = true;
        public boolean applyNavBarPadding = true;
        /** -1 retains the default content safe padding. Navigation is anchored externally. */
        public int contentBottomPaddingPx = -1;
        public boolean resizeForIme = false;
        /** Overlay sheets leave 0; only inset-layout panels use a non-zero anchor. */
        public int anchorAboveBottomPx = 0;
        /**
         * When {@code applyNavBarPadding} is false: keep sheet flush to screen bottom and only
         * grow bottom padding inside the white panel (no external margin / expandedOffset lift).
         * 0 = disabled.
         */
        public int internalBottomDesignPadPx = 0;
        public String logTag = TAG;
    }

    public static boolean isLandscape(Context context) {
        if (context == null) {
            return false;
        }
        Configuration configuration = context.getResources().getConfiguration();
        DisplayMetrics metrics = context.getResources().getDisplayMetrics();
        return configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
                || metrics.widthPixels > metrics.heightPixels;
    }

    public static int resolveTargetHeight(Context context, float heightRatio) {
        DisplayMetrics metrics = context.getResources().getDisplayMetrics();
        int screenHeight = metrics.heightPixels;
        float ratio = heightRatio;
        if (isLandscape(context)) {
            ratio = Math.min(ratio, 0.92f);
        }
        return Math.max(1, Math.round(screenHeight * ratio));
    }

    public static void prepareDialogWindow(BottomSheetDialog dialog, Context context) {
        if (dialog == null || dialog.getWindow() == null || context == null) {
            return;
        }
        DisplayMetrics metrics = context.getResources().getDisplayMetrics();
        WindowCompat.setDecorFitsSystemWindows(dialog.getWindow(), false);
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);
        dialog.getWindow().setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
        SystemUiHelper.applyBottomSheetChrome(context, dialog.getWindow());
    }


    /**
     * 文档内 sheet 的锚定选项：贴底不叠导航栏、按设计稿底部留白、日志带模块名。
     */
    public static Options overlayDocumentSheetOptions(Context context, String logTag) {
        Options options = new Options();
        options.applyNavBarPadding = false;
        if (context != null) {
            options.internalBottomDesignPadPx =
                    context.getResources().getDimensionPixelSize(R.dimen.lolib_function_sheet_bottom_pad);
        }
        options.logTag = logTag != null ? logTag : "BottomSheetAnchor";
        return options;
    }

    public static Options functionOptions(Context context, String logTag) {
        Options options = overlayDocumentSheetOptions(context, logTag);
        options.functionPanel = true;
        return options;
    }

    // Figma 7118:66013, 7084:36293. Measure at the final width so the
    // controls wrap before the scrollable area is calculated.
    private static int panelWidth(View sheet) {
        DisplayMetrics metrics = sheet.getResources().getDisplayMetrics();
        SafeAreaInsets safe = SystemUiHelper.readSafeAreaInsets(sheet);
        int available = metrics.widthPixels - safe.left - safe.right;
        return Math.min(Math.round(375 * metrics.density), Math.max(1, available - Math.round(24 * metrics.density)));
    }

    private static boolean useSidePanel(View sheet, Options options) {
        return options != null && options.functionPanel && isLandscape(sheet.getContext());
    }

    public static void expandRatio(BottomSheetDialog dialog, float heightRatio, Options options) {
        if (dialog == null) {
            return;
        }
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet == null) {
            return;
        }
        int targetHeight = resolveTargetHeight(bottomSheet.getContext(), heightRatio);
        Integer applied = sAppliedHeights.get(dialog);
        if (applied != null && applied == targetHeight) {
            return;
        }
        expandFixed(dialog, targetHeight, options);
        sAppliedHeights.put(dialog, targetHeight);
    }

    public static void clearAppliedHeight(BottomSheetDialog dialog) {
        if (dialog != null) {
            sAppliedHeights.remove(dialog);
        }
    }

    /** 功能面板二级页锁定高度时读取上次 {@link #expandFunctionPanel} / {@link #expandFixed} 结果。 */
    public static int getAppliedHeightPx(BottomSheetDialog dialog) {
        if (dialog == null) {
            return -1;
        }
        Integer applied = sAppliedHeights.get(dialog);
        return applied != null ? applied : -1;
    }

    public static void expandWrapContent(BottomSheetDialog dialog, float maxScreenRatio, Options options) {
        if (dialog == null) {
            return;
        }
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet == null) {
            return;
        }
        Context context = bottomSheet.getContext();
        prepareDialogWindow(dialog, context);
        DisplayMetrics metrics = context.getResources().getDisplayMetrics();
        int screenWidth = metrics.widthPixels;
        int screenHeight = metrics.heightPixels;
        float ratioCap = maxScreenRatio > 0f
                ? maxScreenRatio
                : (isLandscape(context) ? 0.92f : 0.75f);
        int maxHeight = Math.round(screenHeight * ratioCap);

        View contentRoot = bottomSheet.getChildCount() > 0 ? bottomSheet.getChildAt(0) : bottomSheet;
        int widthSpec = View.MeasureSpec.makeMeasureSpec(screenWidth, View.MeasureSpec.EXACTLY);
        int heightSpec = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
        contentRoot.measure(widthSpec, heightSpec);
        int measuredHeight = contentRoot.getMeasuredHeight();
        int targetHeight = Math.min(Math.max(measuredHeight, 1), maxHeight);
        expandFixed(dialog, targetHeight, options);
    }

    /**
     * Function panels: height follows visible content, capped at {@code maxScreenRatio}.
     * Avoids empty space below short panels on tall or differently proportioned screens.
     */
    public static void expandFunctionPanel(BottomSheetDialog dialog, float maxScreenRatio, Options options) {
        if (dialog == null) {
            return;
        }
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet == null) {
            return;
        }
        Context context = bottomSheet.getContext();
        prepareDialogWindow(dialog, context);
        DisplayMetrics metrics = context.getResources().getDisplayMetrics();
        int screenWidth = metrics.widthPixels;
        int screenHeight = metrics.heightPixels;
        float ratioCap = maxScreenRatio > 0f ? maxScreenRatio : FUNCTION_PANEL_HEIGHT_RATIO;
        boolean side = useSidePanel(bottomSheet, options);
        if (side) screenWidth = panelWidth(bottomSheet);
        int maxHeight = side ? Math.round(313 * metrics.density) : Math.round(screenHeight * ratioCap);

        View contentRoot = bottomSheet.getChildCount() > 0 ? bottomSheet.getChildAt(0) : bottomSheet;
        prepareFunctionPanelForMeasurement(contentRoot, screenWidth);

        int widthSpec = View.MeasureSpec.makeMeasureSpec(screenWidth, View.MeasureSpec.EXACTLY);
        int heightSpec = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
        contentRoot.measure(widthSpec, heightSpec);
        int measuredHeight = contentRoot.getMeasuredHeight();
        int targetHeight = Math.min(Math.max(measuredHeight, 1), maxHeight);

        if (side || measuredHeight > maxHeight) {
            if (side) targetHeight = maxHeight;
            applyFunctionPanelScrollCap(contentRoot, targetHeight, screenWidth);
        } else {
            ViewGroup.LayoutParams rootParams = contentRoot.getLayoutParams();
            if (rootParams != null) {
                rootParams.height = ViewGroup.LayoutParams.WRAP_CONTENT;
                contentRoot.setLayoutParams(rootParams);
            }
        }

        if (options == null) {
            options = new Options();
        }
        expandFixed(dialog, targetHeight, options);
        sAppliedHeights.put(dialog, targetHeight);
    }

    private static void prepareFunctionPanelForMeasurement(View root, int screenWidth) {
        if (root == null) {
            return;
        }
        ViewGroup.LayoutParams rootParams = root.getLayoutParams();
        if (rootParams != null) {
            rootParams.height = ViewGroup.LayoutParams.WRAP_CONTENT;
            root.setLayoutParams(rootParams);
        }
        if (!(root instanceof ViewGroup)) {
            return;
        }
        ViewGroup group = (ViewGroup) root;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (child.getVisibility() == View.GONE) {
                continue;
            }
            ViewGroup.LayoutParams childParams = child.getLayoutParams();
            if (childParams instanceof android.widget.LinearLayout.LayoutParams) {
                android.widget.LinearLayout.LayoutParams linearParams =
                        (android.widget.LinearLayout.LayoutParams) childParams;
                if (linearParams.height == 0 && linearParams.weight > 0f) {
                    linearParams.height = ViewGroup.LayoutParams.WRAP_CONTENT;
                    linearParams.weight = 0f;
                    child.setLayoutParams(linearParams);
                }
            }
            if (child instanceof androidx.core.widget.NestedScrollView) {
                ViewGroup.LayoutParams scrollParams = child.getLayoutParams();
                scrollParams.height = ViewGroup.LayoutParams.WRAP_CONTENT;
                child.setLayoutParams(scrollParams);
            } else if (child instanceof ViewGroup) {
                prepareFunctionPanelForMeasurement(child, screenWidth);
            }
        }
    }

    private static void applyFunctionPanelScrollCap(View root, int targetHeight, int screenWidth) {
        if (root == null) {
            return;
        }
        ViewGroup.LayoutParams rootParams = root.getLayoutParams();
        if (rootParams != null) {
            rootParams.height = targetHeight;
            root.setLayoutParams(rootParams);
        }
        if (!(root instanceof ViewGroup)) {
            return;
        }
        int fixedHeight = 0;
        androidx.core.widget.NestedScrollView primaryScroll = null;
        ViewGroup group = (ViewGroup) root;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (child.getVisibility() == View.GONE) {
                continue;
            }
            if (child instanceof androidx.core.widget.NestedScrollView) {
                primaryScroll = (androidx.core.widget.NestedScrollView) child;
            } else {
                fixedHeight += measureViewHeight(child, screenWidth);
            }
        }
        if (primaryScroll != null) {
            ViewGroup.LayoutParams scrollParams = primaryScroll.getLayoutParams();
            scrollParams.height = Math.max(1, targetHeight - fixedHeight);
            primaryScroll.setLayoutParams(scrollParams);
        }
    }

    private static int measureViewHeight(View view, int screenWidth) {
        if (view == null) {
            return 0;
        }
        ViewGroup.LayoutParams params = view.getLayoutParams();
        int widthMeasureSpec = View.MeasureSpec.makeMeasureSpec(screenWidth, View.MeasureSpec.EXACTLY);
        int heightMeasureSpec = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
        if (params != null && params.width > 0 && params.width != ViewGroup.LayoutParams.MATCH_PARENT) {
            widthMeasureSpec = View.MeasureSpec.makeMeasureSpec(params.width, View.MeasureSpec.EXACTLY);
        }
        view.measure(widthMeasureSpec, heightMeasureSpec);
        return view.getMeasuredHeight();
    }

    public static void expandFixed(BottomSheetDialog dialog, int targetHeight, Options options) {
        if (dialog == null || targetHeight <= 0) {
            return;
        }
        if (options == null) {
            options = new Options();
        }
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet == null) {
            return;
        }

        Context context = bottomSheet.getContext();
        prepareDialogWindow(dialog, context);
        int screenHeight = context.getResources().getDisplayMetrics().heightPixels;

        boolean side = useSidePanel(bottomSheet, options);
        if (options.functionPanel) {
            if (side) {
                targetHeight = Math.min(targetHeight, Math.round(313 * context.getResources().getDisplayMetrics().density));
                options.internalBottomDesignPadPx = 0;
                options.applyNavBarPadding = false;
            }
            bottomSheet.setTag(R.id.document_function_side, side);
            // Clip the sheet and its opaque children together, including when switching tabs.
            bottomSheet.setOutlineProvider(side ? PANEL_OUTLINE : BOTTOM_PANEL_OUTLINE);
            bottomSheet.setClipToOutline(true);
            bottomSheet.invalidateOutline();
            if (bottomSheet.getChildCount() > 0) {
                View content = bottomSheet.getChildAt(0);
                if (side) {
                    content.setPadding(content.getPaddingLeft(), content.getPaddingTop(), content.getPaddingRight(), 0);
                    ViewGroup.LayoutParams contentParams = content.getLayoutParams();
                    if (contentParams != null && contentParams.height > targetHeight) {
                        contentParams.height = targetHeight;
                        content.setLayoutParams(contentParams);
                    }
                }
            }
        }
        applyBottomSheetLayout(bottomSheet, targetHeight);
        BottomSheetBehavior<View> behavior = BottomSheetBehavior.from(bottomSheet);
        behavior.setFitToContents(false);
        behavior.setSkipCollapsed(options.skipCollapsed);
        behavior.setHideable(options.hideable);
        behavior.setDraggable(options.draggable);

        // Bottom inset is applied via expandedOffset; add only a small content safe pad here.
        View contentRoot = bottomSheet.getChildCount() > 0 ? bottomSheet.getChildAt(0) : null;
        if (contentRoot != null && options.applyNavBarPadding) {
            int safePad = options.contentBottomPaddingPx >= 0
                    ? options.contentBottomPaddingPx : SystemUiHelper.bottomContentSafePaddingPx(context);
            contentRoot.setPadding(contentRoot.getPaddingLeft(), contentRoot.getPaddingTop(),
                    contentRoot.getPaddingRight(), safePad);
        }

        AnchorState state = new AnchorState(targetHeight, screenHeight, options.logTag,
                options.applyNavBarPadding, options.anchorAboveBottomPx,
                options.internalBottomDesignPadPx, options.resizeForIme);
        bottomSheet.setTag(R.id.document_anchor_state, state);
        bottomSheet.post(() -> {
            if (bottomSheet.getTag(R.id.document_anchor_state) != state) return;
            state.apply(bottomSheet, behavior, false, 0, 0, true);
            bottomSheet.postDelayed(() -> {
                if (dialog.isShowing() && bottomSheet.getTag(R.id.document_anchor_state) == state) {
                    state.apply(bottomSheet, behavior, false, 0, 0, false);
                    if (contentRoot != null) {
                        ViewCompat.requestApplyInsets(contentRoot);
                    }
                }
            }, SHEET_IME_SETTLE_MS);
        });
        installInsetsListener(dialog, bottomSheet, behavior, state);
    }

    private static final ViewOutlineProvider BOTTOM_PANEL_OUTLINE = new ViewOutlineProvider() {
        @Override public void getOutline(View view, android.graphics.Outline outline) {
            int radius = Math.round(24 * view.getResources().getDisplayMetrics().density);
            // Extend the lower corners past the visible area to keep the bottom flush.
            outline.setRoundRect(0, 0, view.getWidth(), view.getHeight() + radius, radius);
        }
    };

    private static final ViewOutlineProvider PANEL_OUTLINE = new ViewOutlineProvider() {
        @Override public void getOutline(View view, android.graphics.Outline outline) {
            outline.setRoundRect(0, 0, view.getWidth(), view.getHeight(),
                    20 * view.getResources().getDisplayMetrics().density);
        }
    };

    private static void applyBottomSheetLayout(FrameLayout bottomSheet, int targetHeight) {
        BottomSheetBehavior.from(bottomSheet).setMaxWidth(-1);
        SheetShadowHelper.install(bottomSheet);
        ViewGroup.LayoutParams layoutParams = bottomSheet.getLayoutParams();
        if (layoutParams == null) {
            return;
        }
        boolean side = Boolean.TRUE.equals(bottomSheet.getTag(R.id.document_function_side));
        layoutParams.width = side ? panelWidth(bottomSheet) : ViewGroup.LayoutParams.MATCH_PARENT;
        layoutParams.height = targetHeight;
        if (layoutParams instanceof CoordinatorLayout.LayoutParams) {
            CoordinatorLayout.LayoutParams clp = (CoordinatorLayout.LayoutParams) layoutParams;
            clp.gravity = side ? Gravity.TOP | Gravity.RIGHT : Gravity.NO_GRAVITY;
            clp.leftMargin = 0;
            clp.rightMargin = side ? Math.round(12 * bottomSheet.getResources().getDisplayMetrics().density)
                    + SystemUiHelper.readSafeAreaInsets(bottomSheet).right : 0;
            clp.topMargin = 0;
            clp.bottomMargin = 0;
        } else if (layoutParams instanceof ViewGroup.MarginLayoutParams) {
            ViewGroup.MarginLayoutParams marginParams = (ViewGroup.MarginLayoutParams) layoutParams;
            marginParams.leftMargin = 0;
            marginParams.rightMargin = 0;
            marginParams.topMargin = 0;
            marginParams.bottomMargin = 0;
        }
        bottomSheet.setLayoutParams(layoutParams);
    }

    private static int getNavigationBarHeightPx(Context context) {
        int id = context.getResources().getIdentifier("navigation_bar_height", "dimen", "android");
        if (id > 0) {
            return context.getResources().getDimensionPixelSize(id);
        }
        return Math.round(48f * context.getResources().getDisplayMetrics().density);
    }

    private static int computeExpandedOffset(
            FrameLayout bottomSheet, int screenHeight, int targetHeight,
            boolean imeVisible, int imeBottomPx, int navigationInsetPx, int anchorAboveBottomPx) {
        int coordinatorHeight = screenHeight;
        View parent = bottomSheet != null ? (View) bottomSheet.getParent() : null;
        if (parent != null && parent.getHeight() > 0) {
            coordinatorHeight = parent.getHeight();
        }
        int visibleBottom = coordinatorHeight;
        return SystemUiHelper.computeSheetExpandedOffset(
                visibleBottom, targetHeight, imeVisible, imeBottomPx,
                navigationInsetPx, anchorAboveBottomPx);
    }

    private static void installInsetsListener(
            BottomSheetDialog dialog,
            FrameLayout bottomSheet,
            BottomSheetBehavior<View> behavior,
            AnchorState state) {
        View contentRoot = bottomSheet.getChildCount() > 0 ? bottomSheet.getChildAt(0) : bottomSheet;
        Context context = bottomSheet.getContext();
        androidx.core.view.OnApplyWindowInsetsListener insetListener = (v, insets) -> {
            boolean imeVisible = insets.isVisible(WindowInsetsCompat.Type.ime());
            int imeBottom = imeVisible
                    ? insets.getInsets(WindowInsetsCompat.Type.ime()).bottom : 0;
            int anchorBottomInset = resolveAnchorBottomInset(
                    insets, context, state.applyNavBarPadding, imeVisible, imeBottom);
            state.apply(bottomSheet, behavior, imeVisible, imeBottom, anchorBottomInset, false);
            // The listener also runs on DecorView. Padding the window lifts the
            // entire sheet and exposes the toolbar underneath it.
            if (v == contentRoot) {
                applyInternalBottomSafePadding(contentRoot, insets, state.internalBottomDesignPadPx);
            }
            return insets;
        };
        ViewCompat.setOnApplyWindowInsetsListener(contentRoot, insetListener);
        if (dialog.getWindow() != null) {
            View decor = dialog.getWindow().getDecorView();
            ViewCompat.setOnApplyWindowInsetsListener(decor, insetListener);
            ViewCompat.requestApplyInsets(decor);
        }
        ViewCompat.requestApplyInsets(contentRoot);
    }

    /**
     * Sheet stays flush to the screen bottom (no expandedOffset nav lift).
     * Only increases bottom padding inside the panel so buttons clear nav/gesture area.
     * Padding is applied inside the white sheet — no external white margin strip.
     */
    public static void installInternalBottomSafePadding(View contentRoot, int designBottomPadPx) {
        if (contentRoot == null || designBottomPadPx <= 0) {
            return;
        }
        ViewCompat.setOnApplyWindowInsetsListener(contentRoot, (v, insets) -> {
            applyInternalBottomSafePadding(v, insets, designBottomPadPx);
            return insets;
        });
        ViewCompat.requestApplyInsets(contentRoot);
    }

    private static int resolveAnchorBottomInset(WindowInsetsCompat insets, Context context,
            boolean applyNavBarPadding, boolean imeVisible, int imeBottomPx) {
        if (imeVisible && imeBottomPx > 0) {
            return imeBottomPx;
        }
        if (!applyNavBarPadding) {
            return 0;
        }
        return SystemUiHelper.bottomInsetForSheet(context, insets);
    }

    private static void applyInternalBottomSafePadding(View view, WindowInsetsCompat insets,
            int designBottomPadPx) {
        if (view == null || designBottomPadPx <= 0) {
            return;
        }
        Context ctx = view.getContext();
        boolean imeVisible = insets != null && insets.isVisible(WindowInsetsCompat.Type.ime());
        int imeBottom = imeVisible && insets != null
                ? insets.getInsets(WindowInsetsCompat.Type.ime()).bottom : 0;
        int bottomPad;
        if (imeVisible && imeBottom > 0) {
            bottomPad = designBottomPadPx;
        } else {
            int navInset = SystemUiHelper.resolveNavigationBottomInset(ctx, insets);
            int safeExtra = SystemUiHelper.getBottomSafeExtraPx(ctx);
            bottomPad = Math.max(designBottomPadPx, navInset + safeExtra);
        }
        view.setPadding(view.getPaddingLeft(), view.getPaddingTop(), view.getPaddingRight(), bottomPad);
    }

    /** Re-request window insets after an input field gains focus (IME lift). */
    public static void requestInsetsRefresh(BottomSheetDialog dialog) {
        if (dialog == null || dialog.getWindow() == null) {
            return;
        }
        View decor = dialog.getWindow().getDecorView();
        ViewCompat.requestApplyInsets(decor);
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet != null && bottomSheet.getChildCount() > 0) {
            ViewCompat.requestApplyInsets(bottomSheet.getChildAt(0));
        }
    }

    private static final class AnchorState {
        private final int targetHeight;
        private final int screenHeight;
        private final String logTag;
        private final boolean applyNavBarPadding;
        private final int anchorAboveBottomPx;
        private final int internalBottomDesignPadPx;
        private boolean expandedOnce;
        private final boolean resizeForIme;

        AnchorState(int targetHeight, int screenHeight, String logTag,
                boolean applyNavBarPadding, int anchorAboveBottomPx, int internalBottomDesignPadPx,
                boolean resizeForIme) {
            this.targetHeight = targetHeight;
            this.resizeForIme = resizeForIme;
            this.screenHeight = screenHeight;
            this.logTag = logTag != null ? logTag : TAG;
            this.applyNavBarPadding = applyNavBarPadding;
            this.anchorAboveBottomPx = Math.max(0, anchorAboveBottomPx);
            this.internalBottomDesignPadPx = Math.max(0, internalBottomDesignPadPx);
        }

        void apply(FrameLayout bottomSheet, BottomSheetBehavior<View> behavior,
                boolean imeVisible, int imeBottomPx, int navigationInsetPx, boolean allowExpandState) {
            if (bottomSheet == null || behavior == null) {
                return;
            }
            int effectiveAnchor = SystemUiHelper.resolveSheetAnchorAboveBottomPx(
                    anchorAboveBottomPx, imeVisible, imeBottomPx);
            int bottomInset = SystemUiHelper.resolveSheetAnchorBottomInset(
                    imeVisible, imeBottomPx, navigationInsetPx, effectiveAnchor);
            boolean side = Boolean.TRUE.equals(bottomSheet.getTag(R.id.document_function_side));
            int gap = side ? Math.round(12 * bottomSheet.getResources().getDisplayMetrics().density) : 0;
            if (side && !imeVisible) bottomInset = SystemUiHelper.readSafeAreaInsets(bottomSheet).navigationBottom;
            int appliedHeight = targetHeight;
            if (resizeForIme || isLandscape(bottomSheet.getContext())) {
                int topInset = SystemUiHelper.readSafeAreaInsets(bottomSheet).top;
                View parent = (View) bottomSheet.getParent();
                int available = parent != null && parent.getHeight() > 0
                        ? Math.min(parent.getHeight(), screenHeight - topInset) : screenHeight - topInset;
                appliedHeight = Math.min(targetHeight,
                        Math.max(1, available - bottomInset - effectiveAnchor - gap * 2));
                if (bottomSheet.getLayoutParams().height != appliedHeight) {
                    applyBottomSheetLayout(bottomSheet, appliedHeight);
                    if (bottomSheet.getChildCount() > 0) {
                        View content = bottomSheet.getChildAt(0);
                        ViewGroup.LayoutParams params = content.getLayoutParams();
                        params.height = appliedHeight;
                        content.setLayoutParams(params);
                    }
                }
            }
            int expandedOffset = computeExpandedOffset(
                    bottomSheet, screenHeight, appliedHeight,
                    imeVisible, imeBottomPx, navigationInsetPx, anchorAboveBottomPx);
            if (side) {
                View parent = (View) bottomSheet.getParent();
                int h = parent == null || parent.getHeight() == 0 ? screenHeight : parent.getHeight();
                int top = Math.max(0, SystemUiHelper.readSafeAreaInsets(bottomSheet).top - (screenHeight - h));
                expandedOffset = Math.max(0, top + (h - top - bottomInset - appliedHeight) / 2);
            }
            behavior.setFitToContents(false);
            behavior.setPeekHeight(appliedHeight, false);
            behavior.setExpandedOffset(expandedOffset);
            if (allowExpandState && !expandedOnce) {
                behavior.setState(BottomSheetBehavior.STATE_EXPANDED);
                expandedOnce = true;
            }
            Log.i(logTag, "sheet_anchored target=" + targetHeight
                    + " offset=" + expandedOffset
                    + " sheetTop=" + bottomSheet.getTop()
                    + " bottomInset=" + bottomInset
                    + " anchorAbove=" + anchorAboveBottomPx
                    + " effectiveAnchor=" + effectiveAnchor
                    + " imeVisible=" + imeVisible
                    + " imeBottom=" + imeBottomPx);
        }
    }
}
