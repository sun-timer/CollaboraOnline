package org.libreoffice.androidlib;

import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Looper;
import android.util.Log;
import android.util.TypedValue;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.appcompat.widget.AppCompatImageButton;

import org.libreoffice.androidlib.ai.AiDialogHelper;
import org.libreoffice.androidlib.calc.CalcFontColorPickerController;
import org.libreoffice.androidlib.calc.CalcMergeCellOptionsController;
import org.libreoffice.androidlib.SystemUiHelper;

import java.util.HashMap;
import java.util.Map;

public class BottomToolbarController {
    private static final String TAG = "BottomToolbarController";

    private static final int[] PREVIEW_MODE_TOOLBAR_ITEM_IDS = new int[] {
            R.id.toolbar_item_mobile_preview,
            R.id.toolbar_item_function,
            R.id.toolbar_item_ai_assistant
    };
    private static final int[] EDIT_MODE_COMMON_TOOLBAR_ITEM_IDS = new int[] {
            R.id.toolbar_item_ai_feature,
            R.id.toolbar_item_character
    };
    private static final int[] EDIT_MODE_WRITER_ONLY_TOOLBAR_ITEM_IDS = new int[] {
            R.id.toolbar_item_paragraph,
            R.id.toolbar_item_insert_image
    };
    private static final int[] EDIT_MODE_CALC_ONLY_TOOLBAR_ITEM_IDS = new int[] {
            R.id.toolbar_item_fill_cell,
            R.id.toolbar_item_merge_cell
    };
    private static final int[] EDIT_MODE_IMPRESS_ONLY_TOOLBAR_ITEM_IDS = new int[] {
            R.id.toolbar_item_slideshow
    };
    private static final int[] TOOLBAR_ITEM_DISPLAY_ORDER = new int[] {
            R.id.toolbar_item_mobile_preview,
            R.id.toolbar_item_function,
            R.id.toolbar_item_ai_assistant,
            R.id.toolbar_item_ai_feature,
            R.id.toolbar_item_character,
            R.id.toolbar_item_paragraph,
            R.id.toolbar_item_insert_image,
            R.id.toolbar_item_slideshow,
            R.id.toolbar_item_fill_cell,
            R.id.toolbar_item_merge_cell
    };
    private static final int[] ALL_TOOLBAR_ITEM_IDS = TOOLBAR_ITEM_DISPLAY_ORDER;
    private static final int TOOLBAR_DEFAULT_HEIGHT_DP = 82;
    private static final int TOOLBAR_LANDSCAPE_HEIGHT_DP = 60;
    private static final int TOOLBAR_LANDSCAPE_ITEM_GAP_DP = 80;
    private static final int TOOLBAR_LANDSCAPE_ITEM_DEFAULT_WIDTH_DP = 108;
    private static final int TOOLBAR_LANDSCAPE_EDGE_PADDING_DP = 12;
    private static final int TOOLBAR_COMPACT_HEIGHT_DP = 48;
    private static final int TOOLBAR_IME_EXTRA_GAP_DP = 4;
    private static final int TOOLBAR_ITEM_COMPACT_WIDTH_DP = 74;
    private static final int QUICK_ACTION_ICON_SIZE_DP = 42;
    private static final int QUICK_ACTION_BUTTON_MIN_WIDTH_DP = 64;
    private static final int QUICK_ACTION_BUTTON_MIN_HEIGHT_DP = 56;
    private static final int QUICK_ACTION_BUTTON_PADDING_H_DP = 8;
    private static final int QUICK_ACTION_BUTTON_PADDING_V_DP = 6;
    private static final int QUICK_ACTION_BUTTON_MARGIN_END_DP = 12;

    private static final QuickActionItem[] CHARACTER_QUICK_ACTION_ITEMS = new QuickActionItem[] {
            new QuickActionItem(R.drawable.lolib_ic_quick_bold, "粗体", ".uno:Bold"),
            new QuickActionItem(R.drawable.lolib_ic_quick_italic, "斜体", ".uno:Italic"),
            new QuickActionItem(R.drawable.lolib_ic_quick_underline, "下划线", ".uno:Underline"),
            new QuickActionItem(R.drawable.lolib_ic_quick_strikeout, "删除线", ".uno:Strikeout"),
            new QuickActionItem(R.drawable.lolib_ic_quick_fontcolor, "字色", QuickActionType.FONT_COLOR),
            new QuickActionItem(R.drawable.lolib_ic_quick_highlight, "高亮", QuickActionType.HIGHLIGHT_COLOR)
    };
    private static final QuickActionItem[] PARAGRAPH_QUICK_ACTION_ITEMS = new QuickActionItem[] {
            new QuickActionItem(R.drawable.lolib_ic_quick_align_left, "左对齐", ".uno:LeftPara"),
            new QuickActionItem(R.drawable.lolib_ic_quick_align_center, "居中对齐", ".uno:CenterPara"),
            new QuickActionItem(R.drawable.lolib_ic_quick_align_right, "右对齐", ".uno:RightPara"),
            new QuickActionItem(R.drawable.lolib_ic_quick_align_justify, "两端对齐", ".uno:JustifyPara"),
            new QuickActionItem(R.drawable.lolib_ic_quick_bullet, "项目符号", ".uno:DefaultBullet"),
            new QuickActionItem(R.drawable.lolib_ic_quick_numbering, "编号", ".uno:DefaultNumbering")
    };

    public interface Host {
        android.content.Context getContext();

        View findViewById(int id);

        int dpToPx(int dp);

        void runOnUiThread(Runnable runnable);

        void showFunctionPanel();

        void switchToViewingMode();

        void toggleMobilePhonePreview();

        void switchToEditMode();

        void showNativeAiPanel();

        void showNativeAiOperationSheet();

        void toastTodo(String text);

        void openLocalImagePickerFromWeb();

        void startSlideShow();

        void executeUnoCommand(String command);

        void fetchCharFormatState(CharFormatCallback callback);
        void executeWriterCharacterToggle(String command);
    }

    public interface CharFormatCallback {
        void onResult(boolean bold, boolean italic, boolean underline, boolean strikethrough);
    }

    private final Host host;
    private LinearLayout bottomToolbarView;
    private View bottomToolbarContentHost;
    private View bottomNavSpacerView;
    private LinearLayout bottomToolbarItemsRow;
    private View quickActionOverlayView;
    private LinearLayout quickActionPanelView;
    private LinearLayout quickActionActionsRow;
    private final Map<Integer, Integer> toolbarBaseItemWidths = new HashMap<>();
    private boolean bottomToolbarCompactMode = false;
    private int bottomToolbarBaseHeightPx = -1;
    private int bottomToolbarImeInsetPx = 0;
    private int navigationBarInsetPx = 0;
    private boolean isImeVisibleForToolbar = false;
    private boolean isEditModeActive = false;
    private boolean isCalcDocument = false;
    private boolean isImpressDocument = false;
    private QuickActionGroup activeQuickActionGroup = QuickActionGroup.NONE;
    private AiDialogHelper.CompactPanelSession colorPickerSession;
    private Integer catalogColorSelectedIndex;

    public BottomToolbarController(Host host) {
        this.host = host;
    }

    public void setup() {
        bottomToolbarView = asLinearLayout(host.findViewById(R.id.doc_bottom_toolbar));
        bottomToolbarContentHost = resolveBottomToolbarContentHost();
        bottomNavSpacerView = host.findViewById(R.id.doc_bottom_nav_spacer);
        bottomToolbarItemsRow = asLinearLayout(host.findViewById(R.id.doc_bottom_toolbar_items_row));
        quickActionOverlayView = host.findViewById(R.id.toolbar_quick_overlay);
        quickActionPanelView = asLinearLayout(host.findViewById(R.id.toolbar_quick_panel));
        quickActionActionsRow = asLinearLayout(host.findViewById(R.id.toolbar_quick_actions));
        cacheToolbarBaseMetricsIfNeeded();
        setupQuickActionPanel();

        bindToolbarClick(R.id.toolbar_item_function, v -> {
            hideQuickActionPanel();
            host.showFunctionPanel();
        });
        bindToolbarClick(R.id.toolbar_item_mobile_preview, v -> {
            hideQuickActionPanel();
            if (isImpressDocument) {
                host.startSlideShow();
            } else {
                host.toggleMobilePhonePreview();
            }
        });
        bindToolbarClick(R.id.toolbar_item_ai_assistant, v -> {
            hideQuickActionPanel();
            host.showNativeAiPanel();
        });
        bindToolbarClick(R.id.toolbar_item_ai_feature, v -> {
            hideQuickActionPanel();
            host.showNativeAiOperationSheet();
        });
        bindToolbarClick(R.id.toolbar_item_character, v -> toggleQuickActionPanel(QuickActionGroup.CHARACTER));
        bindToolbarClick(R.id.toolbar_item_paragraph, v -> toggleQuickActionPanel(QuickActionGroup.PARAGRAPH));
        bindToolbarClick(R.id.toolbar_item_insert_image, v -> {
            hideQuickActionPanel();
            host.openLocalImagePickerFromWeb();
        });
        bindToolbarClick(R.id.toolbar_item_slideshow, v -> {
            hideQuickActionPanel();
            Log.i(TAG, "bottom_toolbar_slideshow");
            host.startSlideShow();
        });
        bindToolbarClick(R.id.toolbar_item_fill_cell, v -> {
            hideQuickActionPanel();
            showColorPicker("背景颜色", ".uno:BackgroundColor", "BackgroundColor.Color");
        });
        bindToolbarClick(R.id.toolbar_item_merge_cell, v -> {
            hideQuickActionPanel();
            showMergeOptions();
        });

        applyImeState(isImeVisibleForToolbar, bottomToolbarImeInsetPx, navigationBarInsetPx);
        updateEditModeState(isEditModeActive, "toolbar_setup");
        if (bottomToolbarItemsRow != null) {
            bottomToolbarItemsRow.post(() -> applyBottomToolbarItemsAlignment(isEditModeActive));
        }
    }

    /** 横竖屏切换：清空残留 layout 后按当前方向重建（不继承另一方向的间距/宽度）。 */
    public void onConfigurationChanged() {
        Runnable task = () -> {
            resetAllToolbarItemLayoutState();
            applyBottomToolbarMode(isEditModeActive);
            Log.i(TAG, "bottom_toolbar_orientation_change landscape=" + isLandscape()
                    + " edit=" + isEditModeActive);
        };
        if (Looper.myLooper() == Looper.getMainLooper()) {
            task.run();
        } else {
            host.runOnUiThread(task);
        }
    }

    private void resetAllToolbarItemLayoutState() {
        if (bottomToolbarItemsRow != null) {
            bottomToolbarItemsRow.setPadding(0, 0, 0, 0);
        }
        resetLandscapeToolbarItemMargins();
        for (int itemId : TOOLBAR_ITEM_DISPLAY_ORDER) {
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            lp.weight = 0f;
            lp.setMarginStart(0);
            item.setLayoutParams(lp);
        }
    }

    public void updateDocumentType(boolean isCalc, boolean isImpress) {
        isCalcDocument = isCalc;
        isImpressDocument = isImpress;
        Runnable applyTask = () -> {
            applyBottomToolbarMode(isEditModeActive);
            if (isCalcDocument) {
                hideQuickActionPanel();
            }
            Log.i(TAG, "bottom_toolbar_doc_type isCalc=" + isCalcDocument
                    + " isImpress=" + isImpressDocument);
        };
        if (Looper.myLooper() == Looper.getMainLooper()) {
            applyTask.run();
        } else {
            host.runOnUiThread(applyTask);
        }
    }

    public void updateEditModeState(boolean isEditMode, String reason) {
        isEditModeActive = isEditMode;
        Runnable applyTask = () -> {
            applyBottomToolbarMode(isEditMode);
            applyImeState(isImeVisibleForToolbar, bottomToolbarImeInsetPx, navigationBarInsetPx);
            Log.i(TAG, "bottom_toolbar_mode edit=" + isEditMode + " reason=" + reason);
        };
        if (Looper.myLooper() == Looper.getMainLooper()) {
            applyTask.run();
        } else {
            host.runOnUiThread(applyTask);
        }
    }

    public void applyImeState(boolean imeVisible, int imeInsetBottom) {
        applyImeState(imeVisible, imeInsetBottom, navigationBarInsetPx);
    }

    public void applyImeState(boolean imeVisible, int imeInsetBottom, int navigationBarInsetBottom) {
        isImeVisibleForToolbar = imeVisible;
        bottomToolbarImeInsetPx = Math.max(0, imeInsetBottom);
        navigationBarInsetPx = Math.max(0, navigationBarInsetBottom);
        int bottomMargin = imeVisible
                ? Math.max(bottomToolbarImeInsetPx, navigationBarInsetPx)
                        + host.dpToPx(TOOLBAR_IME_EXTRA_GAP_DP)
                : 0;
        setBottomToolbarBottomMargin(bottomMargin);
        applyBottomNavSpacer();
        setBottomToolbarBottomPadding(0);
        applyBottomToolbarCompactMode(imeVisible && isEditModeActive);
    }

    /** Side safe area for toolbar buttons (cutout / waterfall in landscape). */
    public void applyHorizontalSafeInsets(int leftPx, int rightPx) {
        View contentHost = resolveBottomToolbarContentHost();
        if (contentHost == null) {
            return;
        }
        SystemUiHelper.applyHorizontalContentPadding(contentHost, leftPx, rightPx);
    }

    private void applyBottomNavSpacer() {
        int spacerHeight = isImeVisibleForToolbar ? 0
                : navigationBarInsetPx + (isLandscape() ? 0 : SystemUiHelper.getBottomSafeExtraPx(host.getContext()));
        SystemUiHelper.applyBottomNavSpacer(bottomNavSpacerView, spacerHeight);
    }

    private int getBottomNavSpacerHeightPx() {
        if (isImeVisibleForToolbar) {
            return 0;
        }
        if (bottomNavSpacerView != null && bottomNavSpacerView.getVisibility() == View.VISIBLE) {
            int measured = bottomNavSpacerView.getHeight();
            if (measured > 0) {
                return measured;
            }
        }
        return navigationBarInsetPx + (isLandscape() ? 0 : SystemUiHelper.getBottomSafeExtraPx(host.getContext()));
    }

    public void hideQuickActionPanel() {
        if (quickActionPanelView != null) {
            quickActionPanelView.removeCallbacks(refreshWriterCharacterActions);
        }
        if (quickActionOverlayView != null) {
            quickActionOverlayView.setVisibility(View.GONE);
        }
        if (quickActionPanelView != null) {
            quickActionPanelView.setVisibility(View.GONE);
        }
        activeQuickActionGroup = QuickActionGroup.NONE;
        updateQuickActionToggleState();
    }

    public int getReservedBottomHeightPx() {
        return getReservedBottomHeightPx(host.dpToPx(16));
    }

    /** Vertical space reserved from parent bottom for FAB / overlays above the bottom toolbar. */
    public int getReservedBottomHeightPx(int clearancePx) {
        int clearance = Math.max(0, clearancePx);
        if (bottomToolbarView == null || bottomToolbarView.getVisibility() != View.VISIBLE) {
            return clearance + getBottomNavSpacerHeightPx();
        }
        int toolbarHeight = bottomToolbarView.getHeight();
        if (toolbarHeight <= 0) {
            toolbarHeight = host.dpToPx(TOOLBAR_DEFAULT_HEIGHT_DP) + getBottomNavSpacerHeightPx();
        }
        int bottomMargin = 0;
        ViewGroup.LayoutParams params = bottomToolbarView.getLayoutParams();
        if (params instanceof ViewGroup.MarginLayoutParams) {
            bottomMargin = ((ViewGroup.MarginLayoutParams) params).bottomMargin;
        }
        return bottomMargin + toolbarHeight + clearance;
    }

    private void bindToolbarClick(int viewId, View.OnClickListener listener) {
        View view = host.findViewById(viewId);
        if (view != null) {
            view.setOnClickListener(v -> {
                Log.i(TAG, "bottom_toolbar_click id=" + viewId);
                listener.onClick(v);
            });
        }
    }

    private void applyBottomToolbarMode(boolean isEditMode) {
        setBottomToolbarItemsVisible(PREVIEW_MODE_TOOLBAR_ITEM_IDS, true);
        setBottomToolbarItemsVisible(EDIT_MODE_COMMON_TOOLBAR_ITEM_IDS, isEditMode);
        setBottomToolbarItemsVisible(EDIT_MODE_WRITER_ONLY_TOOLBAR_ITEM_IDS, isEditMode && !isCalcDocument);
        setBottomToolbarItemsVisible(EDIT_MODE_CALC_ONLY_TOOLBAR_ITEM_IDS, isEditMode && isCalcDocument);
        setBottomToolbarItemsVisible(EDIT_MODE_IMPRESS_ONLY_TOOLBAR_ITEM_IDS, isEditMode && isImpressDocument);
        updateMobilePreviewToolbarItem(isEditMode);
        applyBottomToolbarItemsAlignment(isEditMode);
        if (!isEditMode) {
            hideQuickActionPanel();
        }
    }

    private void updateMobilePreviewToolbarItem(boolean isEditMode) {
        // Reuse the first, evenly distributed reading slot for Impress slideshow.
        // Edit mode already has its own slideshow item at the end of the toolbar.
        View item = host.findViewById(R.id.toolbar_item_mobile_preview);
        if (item != null) {
            item.setVisibility(isImpressDocument && isEditMode ? View.GONE : View.VISIBLE);
            item.setContentDescription(isImpressDocument ? "幻灯片放映" : "适应屏幕");
        }
        View iconView = host.findViewById(R.id.toolbar_item_mobile_preview_icon);
        View labelView = host.findViewById(R.id.toolbar_item_mobile_preview_label);
        if (iconView instanceof ImageView) {
            ((ImageView) iconView).setImageResource(isImpressDocument
                    ? R.drawable.lolib_ic_toolbar_slideshow : R.drawable.lolib_ic_toolbar_mobile_preview);
            iconView.setContentDescription(isImpressDocument ? "幻灯片放映" : "适应屏幕");
        }
        if (labelView instanceof TextView) {
            ((TextView) labelView).setText(isImpressDocument ? "幻灯片放映" : "适应屏幕");
            ((TextView) labelView).setTextColor(0xFF202124);
        }
    }

    private void applyBottomToolbarItemsAlignment(boolean isEditMode) {
        if (bottomToolbarItemsRow == null) {
            return;
        }
        if (isLandscape()) {
            applyLandscapeToolbarLayout(isEditMode);
            return;
        }
        ViewGroup.LayoutParams params = bottomToolbarItemsRow.getLayoutParams();
        if (params == null) {
            return;
        }
        params.width = isEditMode ? ViewGroup.LayoutParams.WRAP_CONTENT : ViewGroup.LayoutParams.MATCH_PARENT;
        bottomToolbarItemsRow.setLayoutParams(params);
        bottomToolbarItemsRow.setGravity(isEditMode
                ? android.view.Gravity.CENTER_VERTICAL
                : android.view.Gravity.CENTER_VERTICAL);
        bottomToolbarItemsRow.setPadding(
                isEditMode ? host.dpToPx(10) : 0,
                0,
                isEditMode ? host.dpToPx(10) : 0,
                0);
        applyPreviewToolbarItemWidths(!isEditMode);
        restorePortraitToolbarItemSpacing();
        updatePortraitToolbarHeight();
    }

    private void applyLandscapeToolbarLayout(boolean isEditMode) {
        if (bottomToolbarItemsRow == null) {
            return;
        }
        resetLandscapeToolbarItemMargins();
        if (!isEditMode) {
            applyLandscapePreviewLayout();
            return;
        }
        applyLandscapeEditLayout();
    }

    /** 清除所有按钮的横屏间距，避免 GONE 项残留 edit 布局参数。 */
    private void resetLandscapeToolbarItemMargins() {
        for (int itemId : TOOLBAR_ITEM_DISPLAY_ORDER) {
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            lp.setMarginStart(0);
            lp.weight = 0f;
            item.setLayoutParams(lp);
        }
    }

    /** 横屏预览：三等分均布（与竖屏预览一致）。 */
    private void applyLandscapePreviewLayout() {
        ViewGroup.LayoutParams params = bottomToolbarItemsRow.getLayoutParams();
        if (params != null) {
            params.width = ViewGroup.LayoutParams.MATCH_PARENT;
            bottomToolbarItemsRow.setLayoutParams(params);
        }
        bottomToolbarItemsRow.setGravity(android.view.Gravity.CENTER_VERTICAL);
        bottomToolbarItemsRow.setPadding(0, host.dpToPx(6), 0, host.dpToPx(6));

        for (int itemId : PREVIEW_MODE_TOOLBAR_ITEM_IDS) {
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            lp.width = 0;
            lp.weight = 1f;
            lp.setMarginStart(0);
            item.setLayoutParams(lp);
        }

        for (int itemId : TOOLBAR_ITEM_DISPLAY_ORDER) {
            if (isPreviewToolbarItem(itemId)) {
                continue;
            }
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            lp.width = getLandscapeToolbarItemWidthPx(itemId);
            lp.weight = 0f;
            item.setLayoutParams(lp);
        }

        updateLandscapeToolbarHeight();
    }

    /** 横屏编辑：固定间距 + 居中（Figma 快捷功能栏）。 */
    private void applyLandscapeEditLayout() {
        ViewGroup.LayoutParams params = bottomToolbarItemsRow.getLayoutParams();
        if (params != null) {
            params.width = ViewGroup.LayoutParams.WRAP_CONTENT;
            bottomToolbarItemsRow.setLayoutParams(params);
        }
        bottomToolbarItemsRow.setGravity(android.view.Gravity.CENTER_VERTICAL);
        bottomToolbarItemsRow.setPadding(0, host.dpToPx(6), 0, host.dpToPx(6));

        int gapPx = host.dpToPx(TOOLBAR_LANDSCAPE_ITEM_GAP_DP);
        boolean firstVisible = true;
        for (int itemId : TOOLBAR_ITEM_DISPLAY_ORDER) {
            View item = host.findViewById(itemId);
            if (item == null || item.getVisibility() != View.VISIBLE) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            lp.width = getLandscapeToolbarItemWidthPx(itemId);
            lp.weight = 0f;
            lp.setMarginStart(firstVisible ? 0 : gapPx);
            item.setLayoutParams(lp);
            configureLandscapeToolbarItemLabel(itemId);
            firstVisible = false;
        }

        updateLandscapeToolbarHeight();
        scheduleLandscapeToolbarCentering();
    }

    private void scheduleLandscapeToolbarCentering() {
        if (bottomToolbarItemsRow == null) {
            return;
        }
        bottomToolbarItemsRow.post(this::centerToolbarItemsRowIfNeeded);
        ViewTreeObserver observer = bottomToolbarItemsRow.getViewTreeObserver();
        observer.addOnGlobalLayoutListener(new ViewTreeObserver.OnGlobalLayoutListener() {
            @Override
            public void onGlobalLayout() {
                ViewTreeObserver current = bottomToolbarItemsRow.getViewTreeObserver();
                if (current.isAlive()) {
                    current.removeOnGlobalLayoutListener(this);
                }
                centerToolbarItemsRowIfNeeded();
            }
        });
    }

    private static boolean isPreviewToolbarItem(int itemId) {
        for (int previewId : PREVIEW_MODE_TOOLBAR_ITEM_IDS) {
            if (previewId == itemId) {
                return true;
            }
        }
        return false;
    }

    private void restorePortraitToolbarItemSpacing() {
        for (int itemId : TOOLBAR_ITEM_DISPLAY_ORDER) {
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            lp.setMarginStart(0);
            item.setLayoutParams(lp);
        }
    }

    private void centerToolbarItemsRowIfNeeded() {
        if (!isLandscape() || bottomToolbarItemsRow == null) {
            return;
        }
        View parent = bottomToolbarItemsRow.getParent() instanceof View
                ? (View) bottomToolbarItemsRow.getParent() : null;
        if (parent == null) {
            return;
        }
        int parentWidth = parent.getWidth();
        int contentWidth = bottomToolbarItemsRow.getWidth();
        if (parentWidth <= 0 || contentWidth <= 0) {
            return;
        }
        int edgePad = host.dpToPx(TOOLBAR_LANDSCAPE_EDGE_PADDING_DP);
        int horizontalPad = contentWidth + edgePad * 2 <= parentWidth
                ? Math.max(edgePad, (parentWidth - contentWidth) / 2)
                : edgePad;
        bottomToolbarItemsRow.setPadding(horizontalPad, host.dpToPx(6), horizontalPad, host.dpToPx(6));
    }

    private void updateLandscapeToolbarHeight() {
        View contentHost = resolveBottomToolbarContentHost();
        if (contentHost == null || bottomToolbarCompactMode) {
            return;
        }
        ViewGroup.LayoutParams toolbarLp = contentHost.getLayoutParams();
        if (toolbarLp == null) {
            return;
        }
        int targetHeight = host.dpToPx(TOOLBAR_LANDSCAPE_HEIGHT_DP);
        if (toolbarLp.height != targetHeight) {
            toolbarLp.height = targetHeight;
            contentHost.setLayoutParams(toolbarLp);
        }
    }

    private void updatePortraitToolbarHeight() {
        View contentHost = resolveBottomToolbarContentHost();
        if (contentHost == null || bottomToolbarCompactMode) {
            return;
        }
        ViewGroup.LayoutParams toolbarLp = contentHost.getLayoutParams();
        if (toolbarLp == null) {
            return;
        }
        int targetHeight = bottomToolbarBaseHeightPx > 0
                ? bottomToolbarBaseHeightPx
                : host.dpToPx(TOOLBAR_DEFAULT_HEIGHT_DP);
        if (toolbarLp.height != targetHeight) {
            toolbarLp.height = targetHeight;
            contentHost.setLayoutParams(toolbarLp);
        }
    }

    private boolean isLandscape() {
        return host.getContext().getResources().getConfiguration().orientation
                == Configuration.ORIENTATION_LANDSCAPE;
    }

    private void applyPreviewToolbarItemWidths(boolean distributeEvenly) {
        for (int itemId : PREVIEW_MODE_TOOLBAR_ITEM_IDS) {
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams rawParams = item.getLayoutParams();
            if (!(rawParams instanceof LinearLayout.LayoutParams)) {
                continue;
            }
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) rawParams;
            if (distributeEvenly) {
                lp.width = 0;
                lp.weight = 1f;
            } else {
                lp.weight = 0f;
                lp.width = toolbarBaseItemWidths.getOrDefault(itemId, host.dpToPx(92));
            }
            item.setLayoutParams(lp);
        }
    }

    private void setBottomToolbarItemsVisible(int[] itemIds, boolean visible) {
        final int visibility = visible ? View.VISIBLE : View.GONE;
        for (int itemId : itemIds) {
            View item = host.findViewById(itemId);
            if (item != null) {
                item.setVisibility(visibility);
            }
        }
    }

    private void setupQuickActionPanel() {
        if (quickActionOverlayView != null) {
            quickActionOverlayView.setOnClickListener(v -> hideQuickActionPanel());
        }
        if (quickActionPanelView != null) {
            quickActionPanelView.setOnClickListener(v -> {
                // Consume clicks so taps inside the panel don't close it.
            });
        }
        hideQuickActionPanel();
    }

    private void toggleQuickActionPanel(QuickActionGroup group) {
        if (!isEditModeActive) {
            return;
        }
        if (activeQuickActionGroup == group && isQuickActionPanelVisible()) {
            hideQuickActionPanel();
            return;
        }
        showQuickActionGroup(group);
    }

    boolean isTextCharacterPanelVisible() {
        return !isCalcDocument && activeQuickActionGroup == QuickActionGroup.CHARACTER
                && isQuickActionPanelVisible();
    }

    void refreshVisibleCharacterPanel() {
        if (!isTextCharacterPanelVisible()) return;
        quickActionPanelView.removeCallbacks(refreshWriterCharacterActions);
        quickActionPanelView.postDelayed(refreshWriterCharacterActions, 80L);
    }

    private boolean isQuickActionPanelVisible() {
        return quickActionPanelView != null && quickActionPanelView.getVisibility() == View.VISIBLE;
    }

    private void showQuickActionGroup(QuickActionGroup group) {
        if (quickActionPanelView == null || quickActionActionsRow == null || quickActionOverlayView == null) {
            return;
        }
        final QuickActionItem[] items = group == QuickActionGroup.CHARACTER
                ? CHARACTER_QUICK_ACTION_ITEMS
                : PARAGRAPH_QUICK_ACTION_ITEMS;
        quickActionActionsRow.removeAllViews();
        for (QuickActionItem item : items) {
            if (isCalcDocument && item.type == QuickActionType.HIGHLIGHT_COLOR) {
                continue;
            }
            quickActionActionsRow.addView(createQuickActionButton(item));
        }

        activeQuickActionGroup = group;
        quickActionOverlayView.setVisibility(View.VISIBLE);
        quickActionPanelView.setVisibility(View.VISIBLE);
        updateQuickActionToggleState();

        if (group == QuickActionGroup.CHARACTER) {
            refreshCharacterQuickActions();
        }
    }

    private final java.util.Map<String, Boolean> pendingCharacterStates = new java.util.HashMap<>();
    private long pendingCharacterDeadline;

    private final Runnable refreshWriterCharacterActions = this::refreshCharacterQuickActions;

    private void refreshCharacterQuickActions() {
        if (!isQuickActionPanelVisible() || activeQuickActionGroup != QuickActionGroup.CHARACTER) {
            return;
        }
        View firstButton = quickActionActionsRow.getChildAt(0);
        host.fetchCharFormatState((bold, italic, underline, strikethrough) -> {
            if (!isQuickActionPanelVisible() || activeQuickActionGroup != QuickActionGroup.CHARACTER
                    || firstButton != quickActionActionsRow.getChildAt(0)) {
                return;
            }
            updateQuickActionToggleVisual(".uno:Bold", bold);
            updateQuickActionToggleVisual(".uno:Italic", italic);
            updateQuickActionToggleVisual(".uno:Underline", underline);
            updateQuickActionToggleVisual(".uno:Strikeout", strikethrough);
            if (!pendingCharacterStates.isEmpty()) {
                quickActionPanelView.removeCallbacks(refreshWriterCharacterActions);
                quickActionPanelView.postDelayed(refreshWriterCharacterActions, 100L);
            }
        });
    }

    private View createQuickActionButton(QuickActionItem item) {
        AppCompatImageButton button = new AppCompatImageButton(host.getContext());
        button.setImageResource(item.iconResId);
        button.setImageTintList(null);
        button.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        button.setAdjustViewBounds(true);
        button.setMaxWidth(host.dpToPx(QUICK_ACTION_ICON_SIZE_DP));
        button.setMaxHeight(host.dpToPx(QUICK_ACTION_ICON_SIZE_DP));
        button.setMinimumWidth(host.dpToPx(QUICK_ACTION_BUTTON_MIN_WIDTH_DP));
        button.setMinimumHeight(host.dpToPx(QUICK_ACTION_BUTTON_MIN_HEIGHT_DP));
        button.setPadding(
                host.dpToPx(QUICK_ACTION_BUTTON_PADDING_H_DP),
                host.dpToPx(QUICK_ACTION_BUTTON_PADDING_V_DP),
                host.dpToPx(QUICK_ACTION_BUTTON_PADDING_H_DP),
                host.dpToPx(QUICK_ACTION_BUTTON_PADDING_V_DP));
        button.setBackgroundResource(R.drawable.lolib_bg_quick_action_chip);
        button.setContentDescription(item.contentDescription);
        if (item.unoCommand != null && !item.unoCommand.isEmpty()) {
            button.setTag(item.unoCommand);
        }
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
        );
        lp.setMarginEnd(host.dpToPx(QUICK_ACTION_BUTTON_MARGIN_END_DP));
        button.setLayoutParams(lp);
        button.setOnClickListener(v -> executeQuickAction(item));
        return button;
    }

    private void executeQuickAction(QuickActionItem item) {
        if (item.type == QuickActionType.FONT_COLOR) {
            if (isCalcDocument || isImpressDocument) {
                showColorPicker("字体颜色", ".uno:Color", "Color.Color");
            } else {
                showColorPicker("字体颜色", ".uno:FontColor", "FontColor.Color");
            }
            return;
        }
        if (item.type == QuickActionType.HIGHLIGHT_COLOR) {
            showColorPicker("荧光颜色", ".uno:CharBackColor", "CharBackColor.Color");
            return;
        }
        if (isTextCharacterPanelVisible()
                && (".uno:Italic".equals(item.unoCommand) || ".uno:Underline".equals(item.unoCommand)
                    || ".uno:Strikeout".equals(item.unoCommand) || ".uno:Bold".equals(item.unoCommand))) {
            if (isImpressDocument) {
                for (int i = 0; i < quickActionActionsRow.getChildCount(); i++) {
                    View button = quickActionActionsRow.getChildAt(i);
                    if (item.unoCommand.equals(button.getTag())) {
                        boolean selected = !button.isSelected();
                        button.setSelected(selected);
                        pendingCharacterStates.put(item.unoCommand, selected);
                        pendingCharacterDeadline = android.os.SystemClock.uptimeMillis() + 800L;
                        break;
                    }
                }
                host.executeUnoCommand(item.unoCommand);
            } else {
                host.executeWriterCharacterToggle(item.unoCommand);
            }
            refreshVisibleCharacterPanel();
            return;
        }
        host.executeUnoCommand(item.unoCommand);
    }

    private void updateQuickActionToggleVisual(String unoCommand, boolean active) {
        if (quickActionActionsRow == null) {
            return;
        }
        Boolean pending = pendingCharacterStates.get(unoCommand);
        if (pending != null) {
            if (pending != active && android.os.SystemClock.uptimeMillis() < pendingCharacterDeadline) return;
            pendingCharacterStates.remove(unoCommand);
        }
        for (int i = 0; i < quickActionActionsRow.getChildCount(); i++) {
            View child = quickActionActionsRow.getChildAt(i);
            if (!(child instanceof AppCompatImageButton)) {
                continue;
            }
            Object tag = child.getTag();
            if (unoCommand.equals(tag)) {
                child.setSelected(active);
                ((AppCompatImageButton) child).setImageTintList(null);
                break;
            }
        }
    }

    /** Figma 123:8867 / Calc·Impress 色板：返回头 + 36 色 6 列网格 BottomSheet。 */
    private void showColorPicker(String title, String unoCommand, String propertyName) {
        CalcFontColorPickerController picker = new CalcFontColorPickerController(
                new CalcFontColorPickerController.Host() {
                    @Override
                    public android.content.Context getContext() {
                        return host.getContext();
                    }

                    @Override
                    public int dpToPx(int dp) {
                        return host.dpToPx(dp);
                    }

                    @Override
                    public Integer getSelectedIndex() {
                        return catalogColorSelectedIndex;
                    }

                    @Override
                    public void onColorSelected(int index, int rgb) {
                        catalogColorSelectedIndex = index;
                        host.executeUnoCommand(buildColorUnoCommand(unoCommand, propertyName, rgb));
                        Log.i(TAG, "catalog_color_picked title=" + title
                                + " index=" + index
                                + " rgb=#" + Integer.toHexString(rgb).toUpperCase()
                                + " cmd=" + unoCommand);
                    }

                    @Override
                    public void onBack() {
                        dismissColorPicker();
                    }
                });
        String emptyColorLabel = (".uno:FontColor".equals(unoCommand) || ".uno:Color".equals(unoCommand)) ? "自动颜色"
                : ".uno:BackgroundColor".equals(unoCommand) ? "无颜色" : null;
        View panel = picker.buildRootView(title, emptyColorLabel);
        colorPickerSession = AiDialogHelper.showCompactPanel(host.getContext(), panel, TAG + ":color");
        Log.i(TAG, "show_catalog_color_picker title=" + title + " cmd=" + unoCommand);
    }

    private void dismissColorPicker() {
        if (colorPickerSession != null) {
            colorPickerSession.dismiss();
            colorPickerSession = null;
        }
    }

    /** 合并单元格选项弹窗（Figma 5274:56201）。 */
    private void showMergeOptions() {
        new CalcMergeCellOptionsController(new CalcMergeCellOptionsController.Host() {
            @Override
            public android.content.Context getContext() {
                return host.getContext();
            }

            @Override
            public int dpToPx(int dp) {
                return host.dpToPx(dp);
            }

            @Override
            public void executeUnoCommand(String command) {
                host.executeUnoCommand(command);
            }
        }).show();
    }

    private String buildColorUnoCommand(String unoCommand, String propertyName, int rgb) {
        return unoCommand + " {\"" + propertyName + "\":{\"type\":\"long\",\"value\":" + rgb + "}}";
    }

    private void updateQuickActionToggleState() {
        setToolbarItemActivated(R.id.toolbar_item_character, activeQuickActionGroup == QuickActionGroup.CHARACTER);
        setToolbarItemActivated(R.id.toolbar_item_paragraph, activeQuickActionGroup == QuickActionGroup.PARAGRAPH);
    }

    private void setToolbarItemActivated(int viewId, boolean activated) {
        View view = host.findViewById(viewId);
        if (view == null) {
            return;
        }
        view.setSelected(activated);
        view.setBackgroundColor(activated ? Color.parseColor("#EAF2FF") : Color.TRANSPARENT);
    }

    private void setBottomToolbarBottomMargin(int bottomMarginPx) {
        if (bottomToolbarView == null) {
            return;
        }
        ViewGroup.LayoutParams params = bottomToolbarView.getLayoutParams();
        if (!(params instanceof ViewGroup.MarginLayoutParams)) {
            return;
        }
        ViewGroup.MarginLayoutParams mlp = (ViewGroup.MarginLayoutParams) params;
        if (mlp.bottomMargin == bottomMarginPx) {
            return;
        }
        mlp.bottomMargin = bottomMarginPx;
        bottomToolbarView.setLayoutParams(mlp);
    }

    private void setBottomToolbarBottomPadding(int bottomPaddingPx) {
        if (bottomToolbarView == null) {
            return;
        }
        if (bottomToolbarView.getPaddingBottom() == bottomPaddingPx) {
            return;
        }
        bottomToolbarView.setPadding(
                bottomToolbarView.getPaddingLeft(),
                bottomToolbarView.getPaddingTop(),
                bottomToolbarView.getPaddingRight(),
                bottomPaddingPx);
    }

    private void applyBottomToolbarCompactMode(boolean compactMode) {
        cacheToolbarBaseMetricsIfNeeded();
        View contentHost = resolveBottomToolbarContentHost();
        if (contentHost == null) {
            return;
        }
        if (bottomToolbarCompactMode == compactMode && toolbarBaseItemWidths.size() == ALL_TOOLBAR_ITEM_IDS.length) {
            return;
        }
        bottomToolbarCompactMode = compactMode;

        ViewGroup.LayoutParams toolbarLp = contentHost.getLayoutParams();
        int targetToolbarHeight = compactMode ? host.dpToPx(TOOLBAR_COMPACT_HEIGHT_DP)
                : isLandscape() ? host.dpToPx(TOOLBAR_LANDSCAPE_HEIGHT_DP)
                : (bottomToolbarBaseHeightPx > 0 ? bottomToolbarBaseHeightPx : host.dpToPx(TOOLBAR_DEFAULT_HEIGHT_DP));
        if (toolbarLp.height != targetToolbarHeight) {
            toolbarLp.height = targetToolbarHeight;
            contentHost.setLayoutParams(toolbarLp);
        }

        for (int itemId : ALL_TOOLBAR_ITEM_IDS) {
            int targetWidth = compactMode
                    ? host.dpToPx(TOOLBAR_ITEM_COMPACT_WIDTH_DP)
                    : resolveToolbarItemWidthPx(itemId);
            setToolbarItemWidth(itemId, targetWidth);
            setToolbarItemLabelVisibility(itemId, !compactMode);
            setToolbarItemVerticalPadding(itemId, compactMode ? 0 : host.dpToPx(4));
        }
        if (!compactMode) {
            applyBottomToolbarItemsAlignment(isEditModeActive);
        }
    }

    private void setToolbarItemVerticalPadding(int itemId, int paddingTopPx) {
        View item = host.findViewById(itemId);
        if (!(item instanceof ViewGroup)) {
            return;
        }
        ViewGroup group = (ViewGroup) item;
        int paddingH = group.getPaddingLeft();
        group.setPadding(paddingH, paddingTopPx, paddingH, group.getPaddingBottom());
    }

    private void cacheToolbarBaseMetricsIfNeeded() {
        View contentHost = resolveBottomToolbarContentHost();
        if (contentHost != null && bottomToolbarBaseHeightPx <= 0) {
            int configured = contentHost.getLayoutParams() != null ? contentHost.getLayoutParams().height : 0;
            bottomToolbarBaseHeightPx = configured > 0 ? configured : host.dpToPx(TOOLBAR_DEFAULT_HEIGHT_DP);
        }
        for (int itemId : ALL_TOOLBAR_ITEM_IDS) {
            if (toolbarBaseItemWidths.containsKey(itemId)) {
                continue;
            }
            View item = host.findViewById(itemId);
            if (item == null) {
                continue;
            }
            ViewGroup.LayoutParams lp = item.getLayoutParams();
            if (lp != null && lp.width > 0) {
                toolbarBaseItemWidths.put(itemId, lp.width);
            }
        }
    }

    private int getLandscapeToolbarItemWidthPx(int itemId) {
        Integer cached = toolbarBaseItemWidths.get(itemId);
        if (cached != null && cached > 0) {
            return cached;
        }
        return host.dpToPx(TOOLBAR_LANDSCAPE_ITEM_DEFAULT_WIDTH_DP);
    }

    /** 仅横屏：标签占满按钮宽度，避免长文案被裁切。 */
    private void configureLandscapeToolbarItemLabel(int itemId) {
        View item = host.findViewById(itemId);
        if (!(item instanceof ViewGroup)) {
            return;
        }
        ViewGroup group = (ViewGroup) item;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (!(child instanceof TextView)) {
                continue;
            }
            TextView label = (TextView) child;
            ViewGroup.LayoutParams lp = label.getLayoutParams();
            if (lp != null) {
                lp.width = ViewGroup.LayoutParams.MATCH_PARENT;
                label.setLayoutParams(lp);
            }
            label.setGravity(android.view.Gravity.CENTER_HORIZONTAL);
            label.setMaxLines(1);
            label.setEllipsize(null);
        }
    }

    private int resolveToolbarItemWidthPx(int itemId) {
        return toolbarBaseItemWidths.getOrDefault(itemId, host.dpToPx(92));
    }

    private void setToolbarItemWidth(int itemId, int targetWidthPx) {
        View item = host.findViewById(itemId);
        if (item == null) {
            return;
        }
        ViewGroup.LayoutParams lp = item.getLayoutParams();
        if (lp == null || lp.width == targetWidthPx) {
            return;
        }
        lp.width = targetWidthPx;
        item.setLayoutParams(lp);
    }

    private void setToolbarItemLabelVisibility(int itemId, boolean visible) {
        View item = host.findViewById(itemId);
        if (!(item instanceof ViewGroup)) {
            return;
        }
        final int labelVisibility = visible ? View.VISIBLE : View.GONE;
        ViewGroup group = (ViewGroup) item;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (child instanceof TextView) {
                child.setVisibility(labelVisibility);
            }
        }
    }

    private View resolveBottomToolbarContentHost() {
        if (bottomToolbarContentHost != null) {
            return bottomToolbarContentHost;
        }
        bottomToolbarContentHost = host.findViewById(R.id.doc_bottom_toolbar_content);
        if (bottomToolbarContentHost == null && bottomToolbarView != null
                && bottomToolbarView.getChildCount() > 0) {
            bottomToolbarContentHost = bottomToolbarView.getChildAt(0);
        }
        return bottomToolbarContentHost;
    }

    private LinearLayout asLinearLayout(View view) {
        return view instanceof LinearLayout ? (LinearLayout) view : null;
    }

    private enum QuickActionGroup {
        NONE,
        CHARACTER,
        PARAGRAPH
    }

    private enum QuickActionType {
        UNO,
        FONT_COLOR,
        HIGHLIGHT_COLOR
    }

    private static final class QuickActionItem {
        final int iconResId;
        final String contentDescription;
        final String unoCommand;
        final QuickActionType type;

        QuickActionItem(int iconResId, String contentDescription, String unoCommand) {
            this.iconResId = iconResId;
            this.contentDescription = contentDescription;
            this.unoCommand = unoCommand;
            this.type = QuickActionType.UNO;
        }

        QuickActionItem(int iconResId, String contentDescription, QuickActionType type) {
            this.iconResId = iconResId;
            this.contentDescription = contentDescription;
            this.unoCommand = "";
            this.type = type;
        }
    }
}
