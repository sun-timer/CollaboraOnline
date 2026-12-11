package org.libreoffice.androidlib;

import android.app.AlertDialog;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.util.Log;
import android.text.Editable;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.TextView;


import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;

import com.google.android.material.bottomsheet.BottomSheetDialog;

import org.libreoffice.androidlib.ai.AiDialogHelper;

public class FindReplaceSheetController {
    public interface Host {
        android.content.Context getContext();

        int dpToPx(int dp);

        /** 顶部栏实际像素高度（横屏悬浮弹窗定位用）。 */
        int getTopToolbarHeightPx();

        /** 文档底栏 + 三键导航占位（竖屏 BottomSheet 锚点用）。 */
        int getBottomChromeHeightPx();

        void hideKeyboardForBottomSheet();

        void runFindBridge(String js);

        void ensureEditModeThen(Runnable action);

        boolean isEditModeActive();

        void onFindReplaceEditDispatched(boolean replaceAll);
    }

    private final Host host;
    private BottomSheetDialog mainDialog;
    private BottomSheetDialog settingsDialog;
    private View mainPanel;
    private View settingsPanel;
    private AlertDialog floatingDialog;
    private AlertDialog floatingSettingsDialog;
    private boolean replaceTabActive = false;
    /** 编辑模式才有替换；预览只查找。 */
    private boolean replaceEnabled = false;
    private boolean floatingPlaced = false;
    private int floatingX;
    private int floatingY;
    private float dragLastRawX;
    private float dragLastRawY;
    private boolean caseSensitive = false;
    private boolean wholeWord = false;
    private boolean syncingQueryFields = false;

    private EditText findQueryView;
    private EditText replaceQueryView;
    private EditText replaceWithView;
    private TextView searchStatusView;
    private TextView replaceSearchStatusView;
    private TextView findPrevView;
    private TextView findNextView;
    private TextView replacePrevView;
    private TextView replaceNextView;
    private TextView replaceAllView;
    private TextView replaceOneView;
    /** 竖屏主弹窗锚定高度，设置页与之对齐避免高度跳变。 */
    private int portraitSheetTargetHeightPx;

    public FindReplaceSheetController(Host host) {
        this.host = host;
    }

    public void show() {
        dismiss();
        host.hideKeyboardForBottomSheet();
        replaceEnabled = host.isEditModeActive();
        floatingPlaced = false;
        View panel = LayoutInflater.from(host.getContext()).inflate(R.layout.lolib_sheet_find_replace, null);
        mainPanel = panel;
        bindMainPanel(panel);
        floatingDialog = BottomSheetAnchorHelper.isLandscape(host.getContext())
                ? showFloatingDialog(panel) : showPortraitFindDialog(panel);
    }

    public void onConfigurationChanged() {
        floatingPlaced = false;
        reflowFindWindow(floatingDialog, mainPanel);
        reflowFindWindow(floatingSettingsDialog, settingsPanel);
    }

    private void reflowFindWindow(AlertDialog dialog, View panel) {
        if (dialog == null || !dialog.isShowing() || dialog.getWindow() == null || panel == null) return;
        Window window = dialog.getWindow();
        android.util.DisplayMetrics metrics = host.getContext().getResources().getDisplayMetrics();
        androidx.core.view.WindowInsetsCompat insets = ViewCompat.getRootWindowInsets(window.getDecorView());
        androidx.core.graphics.Insets safe = insets == null ? androidx.core.graphics.Insets.NONE :
                insets.getInsets(WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
        int keyboard = insets == null ? 0 : insets.getInsets(WindowInsetsCompat.Type.ime()).bottom;
        boolean landscape = BottomSheetAnchorHelper.isLandscape(host.getContext());
        boolean gutter = Boolean.TRUE.equals(panel.getTag(R.id.document_landscape_panel_controller));
        int padding = gutter ? host.dpToPx(40) : 0;
        int gap = host.dpToPx(12);
        int width = Math.max(1, metrics.widthPixels - safe.left - safe.right - padding);
        adaptFindContent(panel, landscape);
        ViewGroup.LayoutParams params = panel.getLayoutParams();
        if (params != null && params.width != width) { params.width = width; panel.setLayoutParams(params); }
        panel.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        int available = Math.max(1, metrics.heightPixels - safe.top - Math.max(safe.bottom, keyboard) - 2 * gap);
        int height = Math.min(available, panel.getMeasuredHeight() + padding);
        WindowManager.LayoutParams attrs = window.getAttributes();
        int x = safe.left;
        int y = metrics.heightPixels - Math.max(safe.bottom, keyboard) - height;
        if (attrs.width != width + padding || attrs.height != height || attrs.x != x || attrs.y != y ||
                attrs.gravity != (Gravity.TOP | Gravity.START)) {
            attrs.gravity = Gravity.TOP | Gravity.START;
            attrs.width = width + padding; attrs.height = height; attrs.x = x; attrs.y = y;
            window.setAttributes(attrs);
        }
    }

    private void adaptFindContent(View panel, boolean landscape) {
        if (!(panel instanceof LinearLayout) || panel.findViewById(R.id.find_tab_bar) == null) return;
        FindLayoutState state = (FindLayoutState) panel.getTag(R.id.document_find_layout);
        if (state == null) {
            state = new FindLayoutState((LinearLayout) panel);
            panel.setTag(R.id.document_find_layout, state);
        }
        state.apply(landscape);
    }

    private final class FindLayoutState {
        final LinearLayout root, header;
        final View tabs, title;
        final LinearLayout.LayoutParams tabParams;
        final FrameLayout tabHost;
        final SectionLayoutState find, replace;
        boolean applied;
        FindLayoutState(LinearLayout root) {
            this.root = root;
            header = (LinearLayout) root.getChildAt(0);
            tabs = root.findViewById(R.id.find_tab_bar);
            title = root.findViewById(R.id.find_sheet_title);
            tabParams = new LinearLayout.LayoutParams((LinearLayout.LayoutParams) tabs.getLayoutParams());
            tabHost = new FrameLayout(host.getContext());
            find = new SectionLayoutState(root.findViewById(R.id.find_panel_find));
            replace = new SectionLayoutState(root.findViewById(R.id.find_panel_replace));
        }
        void apply(boolean landscape) {
            if (applied == landscape) return;
            applied = landscape;
            ((ViewGroup) tabs.getParent()).removeView(tabs);
            if (landscape) {
                title.setVisibility(replaceEnabled ? View.GONE : View.VISIBLE);
                FrameLayout.LayoutParams centeredTabs = new FrameLayout.LayoutParams(
                        host.dpToPx(344), host.dpToPx(38), Gravity.CENTER);
                tabHost.addView(tabs, centeredTabs);
                header.addView(tabHost, 1, new LinearLayout.LayoutParams(0, host.dpToPx(48), 1));
                tabHost.setVisibility(replaceEnabled ? View.VISIBLE : View.GONE);
            } else {
                header.removeView(tabHost);
                root.addView(tabs, 1, tabParams);
                title.setVisibility(View.VISIBLE);
            }
            find.apply(landscape); replace.apply(landscape);
        }
    }

    private final class SectionLayoutState {
        final LinearLayout section;
        final java.util.List<View> children = new java.util.ArrayList<>();
        final java.util.List<LinearLayout.LayoutParams> original = new java.util.ArrayList<>();
        SectionLayoutState(LinearLayout section) {
            this.section = section;
            for (int i = 0; i < section.getChildCount(); i++) {
                View child = section.getChildAt(i);
                children.add(child);
                original.add(new LinearLayout.LayoutParams((LinearLayout.LayoutParams) child.getLayoutParams()));
            }
        }
        void apply(boolean landscape) {
            for (View child : children) if (child.getParent() instanceof ViewGroup)
                ((ViewGroup) child.getParent()).removeView(child);
            section.removeAllViews();
            section.setOrientation(landscape ? LinearLayout.HORIZONTAL : LinearLayout.VERTICAL);
            section.setGravity(landscape ? Gravity.CENTER_VERTICAL : Gravity.TOP);
            if (!landscape) {
                for (int i = 0; i < children.size(); i++) section.addView(children.get(i), original.get(i));
                return;
            }
            LinearLayout fields = new LinearLayout(host.getContext());
            fields.setOrientation(LinearLayout.VERTICAL);
            LinearLayout.LayoutParams fieldsParams = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 2);
            fieldsParams.setMarginEnd(host.dpToPx(12));
            section.addView(fields, fieldsParams);
            for (int i = 0; i < children.size(); i++) {
                View child = children.get(i);
                if (i == children.size() - 1) {
                    section.addView(child, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
                } else {
                    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(original.get(i));
                    lp.width = ViewGroup.LayoutParams.MATCH_PARENT; lp.weight = 0;
                    lp.topMargin = i == 0 ? 0 : host.dpToPx(6);
                    fields.addView(child, lp);
                }
            }
        }
    }

    public void dismiss() {
        host.runFindBridge("AndroidFindReplaceBridge.cancelPending()");
        dismissSettings();
        portraitSheetTargetHeightPx = 0;
        floatingPlaced = false;
        if (floatingDialog != null) {
            floatingDialog.dismiss();
            floatingDialog = null;
        }
        if (mainDialog != null) {
            mainDialog.dismiss();
            mainDialog = null;
        }
    }

    /** Size the floating window to the currently visible tab, plus transparent shadow space. */
    private void applyFloatingPanelSize(View panel, AlertDialog dialog, int targetWidthPx, int maxHeightPx) {
        if (dialog == null || dialog.getWindow() == null || panel == null) {
            return;
        }
        int shadowMargin = host.dpToPx(20);
        panel.post(() -> {
            Window window = dialog.getWindow();
            if (window == null || !dialog.isShowing()) {
                return;
            }
            // GONE tabs must not contribute height: the tab callbacks resize the
            // window again when switching between find and replace.
            int widthSpec = View.MeasureSpec.makeMeasureSpec(targetWidthPx, View.MeasureSpec.EXACTLY);
            int heightSpec = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
            panel.measure(widthSpec, heightSpec);
            int contentHeight = Math.max(panel.getMeasuredHeight(), 1);
            ViewGroup.LayoutParams lp = panel.getLayoutParams();
            if (lp != null) {
                lp.width = targetWidthPx;
                lp.height = ViewGroup.LayoutParams.WRAP_CONTENT;
                panel.setLayoutParams(lp);
            }
            int windowWidth = targetWidthPx + shadowMargin * 2;
            int windowHeight = Math.min(contentHeight + shadowMargin * 2, maxHeightPx);
            window.setLayout(windowWidth, windowHeight);
            WindowManager.LayoutParams attrs = window.getAttributes();
            attrs.gravity = Gravity.TOP | Gravity.START;
            attrs.x = floatingX;
            attrs.y = floatingY;
            window.setAttributes(attrs);
            Log.i("FindReplaceSheet", "find_panel_size content=" + targetWidthPx + "x" + contentHeight
                    + " window=" + windowWidth + "x" + windowHeight + " replace=" + replaceTabActive);
        });
    }

    /** Portrait find and settings panels follow the keyboard without resizing the document view. */
    private AlertDialog showPortraitFindDialog(View panel) {
        AlertDialog dialog = new AlertDialog.Builder(host.getContext()).create();
        final int[] bottomInset = {0};
        android.widget.ScrollView scroll = new android.widget.ScrollView(host.getContext()) {
            @Override protected void onMeasure(int widthSpec, int heightSpec) {
                int available = Math.max(host.dpToPx(80),
                        getResources().getDisplayMetrics().heightPixels - bottomInset[0] - host.dpToPx(24));
                int mode = MeasureSpec.getMode(heightSpec);
                int size = MeasureSpec.getSize(heightSpec);
                int limit = mode == MeasureSpec.UNSPECIFIED ? available : Math.min(size, available);
                super.onMeasure(widthSpec, MeasureSpec.makeMeasureSpec(limit, MeasureSpec.AT_MOST));
            }
        };
        panel.setBackgroundResource(R.drawable.lolib_bg_find_bottom_panel);
        scroll.addView(panel, new android.widget.ScrollView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        dialog.setView(scroll, 0, 0, 0, 0);
        AiDialogHelper.applyCloseOnlyDismiss(dialog);
        AiDialogHelper.applyTransparentWindow(dialog);
        dialog.show();
        Window window = dialog.getWindow();
        if (window != null) {
            window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);
            window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            WindowManager.LayoutParams attrs = window.getAttributes();
            attrs.gravity = Gravity.BOTTOM;
            attrs.x = 0;
            window.setAttributes(attrs);
            View decor = window.getDecorView();
            ViewCompat.setOnApplyWindowInsetsListener(decor, (v, insets) -> {
                int bottom = insets.isVisible(WindowInsetsCompat.Type.ime())
                        ? insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                        : insets.getInsets(WindowInsetsCompat.Type.navigationBars()).bottom;
                if (bottomInset[0] != bottom) {
                    bottomInset[0] = bottom;
                    scroll.requestLayout();
                }
                reflowFindWindow(dialog, panel);
                return insets;
            });
            ViewCompat.requestApplyInsets(decor);
        }
        return dialog;
    }

    /** 悬浮查找窗：默认在顶栏下方靠右，按住标题可拖开，避免挡住正文。 */
    private AlertDialog showFloatingDialog(View panel) {
        android.content.Context context = host.getContext();
        AlertDialog dialog = new AlertDialog.Builder(context).create();
        // Keep the shadow gutter transparent and outside the white content card.
        int shadowMargin = host.dpToPx(20);
        FrameLayout content = new FrameLayout(context);
        content.setPadding(shadowMargin, shadowMargin, shadowMargin, shadowMargin);
        content.setClipChildren(false);
        content.setClipToPadding(false);
        android.widget.ScrollView scroll = new android.widget.ScrollView(context);
        scroll.addView(panel, new android.widget.ScrollView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        content.addView(scroll, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        panel.setTag(R.id.document_landscape_panel_controller, Boolean.TRUE);
        dialog.setView(content, 0, 0, 0, 0);
        AiDialogHelper.applyCloseOnlyDismiss(dialog);
        AiDialogHelper.applyTransparentWindow(dialog);
        panel.setBackgroundResource(R.drawable.lolib_bg_find_floating_panel);
        dialog.show();
        if (dialog.getWindow() != null) {
            // The shared helper uses a white window card; only our content is white.
            dialog.getWindow().setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            // AlertDialog 默认 dimAmount=0.6f 有遮罩，需清除（文档保持可见）。
            WindowManager.LayoutParams layoutParams = dialog.getWindow().getAttributes();
            layoutParams.dimAmount = 0f;
            dialog.getWindow().setAttributes(layoutParams);
            dialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);

            android.util.DisplayMetrics metrics = context.getResources().getDisplayMetrics();
            int screenW = metrics.widthPixels;
            int screenH = metrics.heightPixels;
            int targetW = Math.min(host.dpToPx(375), screenW - host.dpToPx(72));
            int maxH = (int) (screenH * 0.92f);
            applyFloatingPanelSize(panel, dialog, targetW, maxH);
            // 阴影：透明窗口下 root elevation 提供投影（设计稿 #0000001f 淡阴影）。
            panel.setElevation(host.dpToPx(12));
            panel.setOutlineProvider(new android.view.ViewOutlineProvider() {
                @Override
                public void getOutline(android.view.View view, android.graphics.Outline outline) {
                    outline.setRoundRect(0, 0, view.getWidth(), view.getHeight(), host.dpToPx(16));
                }
            });
            panel.setClipToOutline(true);

            WindowManager.LayoutParams placed = dialog.getWindow().getAttributes();
            placed.gravity = Gravity.TOP | Gravity.START;
            if (!floatingPlaced) {
                int margin = host.dpToPx(16);
                floatingX = Math.max(margin, screenW - targetW - shadowMargin * 2 - margin);
                floatingY = host.getTopToolbarHeightPx() + host.dpToPx(8);
                floatingPlaced = true;
            }
            placed.x = floatingX;
            placed.y = floatingY;
            dialog.getWindow().setAttributes(placed);
            attachDragHandle(dialog, panel.findViewById(R.id.find_sheet_title));
            installFloatingInsets(dialog, panel);
            panel.post(() -> reflowFindWindow(dialog, panel));
        }
        return dialog;
    }

    private void applyFindMode(View panel) {
        TextView title = panel.findViewById(R.id.find_sheet_title);
        View tabBar = panel.findViewById(R.id.find_tab_bar);
        if (title != null) {
            title.setText(replaceEnabled ? "查找替换" : "查找");
        }
        if (tabBar != null) {
            tabBar.setVisibility(replaceEnabled ? View.VISIBLE : View.GONE);
        }
    }

    private void relayoutFloating(View panel) {
        reflowFindWindow(floatingDialog, panel);
    }

    private void attachDragHandle(AlertDialog dialog, View handle) {
        if (handle == null) {
            return;
        }
        handle.setOnTouchListener((v, event) -> {
            if (dialog.getWindow() == null) {
                return false;
            }
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    dragLastRawX = event.getRawX();
                    dragLastRawY = event.getRawY();
                    return true;
                case MotionEvent.ACTION_MOVE:
                    int dx = Math.round(event.getRawX() - dragLastRawX);
                    int dy = Math.round(event.getRawY() - dragLastRawY);
                    dragLastRawX = event.getRawX();
                    dragLastRawY = event.getRawY();
                    moveFloatingWindow(dialog, floatingX + dx, floatingY + dy);
                    return true;
                default:
                    return true;
            }
        });
    }

    private void moveFloatingWindow(AlertDialog dialog, int x, int y) {
        Window window = dialog.getWindow();
        if (window == null) {
            return;
        }
        android.util.DisplayMetrics metrics = host.getContext().getResources().getDisplayMetrics();
        int windowW = window.getDecorView().getWidth();
        int windowH = window.getDecorView().getHeight();
        WindowManager.LayoutParams lp = window.getAttributes();
        if (windowW <= 0) {
            windowW = lp.width > 0 ? lp.width : 0;
        }
        if (windowH <= 0) {
            windowH = lp.height > 0 ? lp.height : 0;
        }
        int maxX = Math.max(0, metrics.widthPixels - windowW);
        int maxY = Math.max(0, metrics.heightPixels - windowH);
        floatingX = Math.max(0, Math.min(x, maxX));
        floatingY = Math.max(0, Math.min(y, maxY));
        lp.gravity = Gravity.TOP | Gravity.START;
        lp.x = floatingX;
        lp.y = floatingY;
        window.setAttributes(lp);
    }

    private void installFloatingInsets(AlertDialog dialog, View panel) {
        Window window = dialog.getWindow();
        if (window == null) return;
        ViewCompat.setOnApplyWindowInsetsListener(window.getDecorView(), (v, insets) -> {
            reflowFindWindow(dialog, panel);
            return insets;
        });
        ViewCompat.requestApplyInsets(window.getDecorView());
    }

    private void bindMainPanel(View panel) {
        TextView findTab = panel.findViewById(R.id.find_tab_find);
        TextView replaceTab = panel.findViewById(R.id.find_tab_replace);
        LinearLayout findPanel = panel.findViewById(R.id.find_panel_find);
        LinearLayout replacePanel = panel.findViewById(R.id.find_panel_replace);
        EditText findQuery = panel.findViewById(R.id.find_query_input);
        EditText replaceQuery = panel.findViewById(R.id.find_replace_query_input);
        EditText replaceWith = panel.findViewById(R.id.find_replace_with_input);
        for (EditText input : new EditText[] {findQuery, replaceQuery}) {
            android.graphics.drawable.Drawable searchIcon = host.getContext()
                    .getDrawable(R.drawable.lolib_ic_figma_find_search).mutate();
            searchIcon.setBounds(0, 0, host.dpToPx(28), host.dpToPx(28));
            input.setCompoundDrawablesRelative(searchIcon, null, null, null);
            input.setCompoundDrawablePadding(host.dpToPx(4));
        }

        ImageButton close = panel.findViewById(R.id.find_sheet_close);
        ImageButton settings = panel.findViewById(R.id.find_sheet_settings);
        TextView findPrev = panel.findViewById(R.id.find_btn_prev);
        TextView findNext = panel.findViewById(R.id.find_btn_next);
        TextView replacePrev = panel.findViewById(R.id.find_replace_btn_prev);
        TextView replaceNext = panel.findViewById(R.id.find_replace_btn_next);
        TextView replaceAll = panel.findViewById(R.id.find_replace_btn_all);
        TextView replaceOne = panel.findViewById(R.id.find_replace_btn_one);

        applyFindMode(panel);

        findQueryView = findQuery;
        replaceQueryView = replaceQuery;
        replaceWithView = replaceWith;
        findPrevView = findPrev;
        findNextView = findNext;
        replacePrevView = replacePrev;
        replaceNextView = replaceNext;
        replaceAllView = replaceAll;
        replaceOneView = replaceOne;
		if (findQuery != null && findQuery.getParent() instanceof LinearLayout) {
			searchStatusView = new TextView(host.getContext());
			searchStatusView.setTextColor(Color.rgb(190, 45, 45));
			searchStatusView.setTextSize(12);
			searchStatusView.setVisibility(View.GONE);
			((LinearLayout) findQuery.getParent()).addView(searchStatusView, 1,
					new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
		}
		if (replaceQuery != null && replaceQuery.getParent() instanceof LinearLayout) {
			replaceSearchStatusView = new TextView(host.getContext());
			replaceSearchStatusView.setTextColor(Color.rgb(190, 45, 45));
			replaceSearchStatusView.setTextSize(12);
			replaceSearchStatusView.setVisibility(View.GONE);
			((LinearLayout) replaceQuery.getParent()).addView(replaceSearchStatusView, 1,
					new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
		}

        Runnable showFindTab = () -> {
            replaceTabActive = false;
            if (findTab != null) {
                styleTab(findTab, true);
            }
            if (replaceTab != null) {
                styleTab(replaceTab, false);
            }
            findPanel.setVisibility(View.VISIBLE);
            replacePanel.setVisibility(View.GONE);
            refreshStateColors();
            relayoutFloating(panel);
        };
        Runnable showReplaceTab = () -> {
            replaceTabActive = true;
            if (findTab != null) {
                styleTab(findTab, false);
            }
            if (replaceTab != null) {
                styleTab(replaceTab, true);
            }
            findPanel.setVisibility(View.GONE);
            replacePanel.setVisibility(View.VISIBLE);
            mirrorQueryField(findQuery, replaceQuery);
            refreshStateColors();
            relayoutFloating(panel);
        };

        if (findTab != null) {
            findTab.setOnClickListener(v -> showFindTab.run());
        }
        if (replaceTab != null) {
            replaceTab.setOnClickListener(v -> {
                if (replaceEnabled) {
                    showReplaceTab.run();
                }
            });
        }
        close.setOnClickListener(v -> dismiss());
        settings.setOnClickListener(v -> showSettings());

        TextWatcher syncWatcher = new SimpleTextWatcher(() -> {
            if (syncingQueryFields) {
                return;
            }
            if (replaceTabActive) {
                mirrorQueryField(replaceQuery, findQuery);
            } else {
                mirrorQueryField(findQuery, replaceQuery);
            }
            refreshStateColors();
            pushOptionsToBridge();
			if (searchStatusView != null) searchStatusView.setVisibility(View.GONE);
			if (replaceSearchStatusView != null) replaceSearchStatusView.setVisibility(View.GONE);
        });
        findQuery.addTextChangedListener(syncWatcher);
        replaceQuery.addTextChangedListener(syncWatcher);
        replaceWith.addTextChangedListener(new SimpleTextWatcher(() -> {
            refreshStateColors();
            pushOptionsToBridge();
        }));
        installKeyboardLift(findQuery, replaceQuery, replaceWith);

        findPrev.setOnClickListener(v -> runFindAction(
                buildPreviousFindJs(replaceTabActive ? replaceQuery : findQuery)));
        findNext.setOnClickListener(v -> runFindAction(
                buildFindJs(replaceTabActive ? replaceQuery : findQuery)));
        findNext.setOnLongClickListener(v -> {
            runFindAction(buildFindJs(replaceTabActive ? replaceQuery : findQuery));
            return true;
        });

        replacePrev.setOnClickListener(v -> runReplaceNavigation(
                buildPreviousFindJs(replaceQuery)));
        replaceNext.setOnClickListener(v -> runReplaceNavigation(
                buildFindJs(replaceQuery)));
        replaceAll.setOnClickListener(v -> runReplaceAction(
                buildReplaceJs(replaceQuery, replaceWith, true), true, hasText(replaceQuery)));
        replaceOne.setOnClickListener(v -> runReplaceAction(
                buildReplaceJs(replaceQuery, replaceWith, false), false, hasText(replaceQuery)));

        showFindTab.run();
        pushOptionsToBridge();
    }

	public void onSearchResult(String query, String status) {
		if (findQueryView == null || query == null) return;
		String activeQuery = (replaceTabActive && replaceQueryView != null)
				? replaceQueryView.getText().toString().trim() : findQueryView.getText().toString().trim();
		if (!query.equals(activeQuery)) return;
		TextView target = replaceTabActive ? replaceSearchStatusView : searchStatusView;
		if (target == null) return;
		String message = "notFound".equals(status) ? "未查到关键词" : "timeout".equals(status) ? "查找超时，请重新打开文档" : "error".equals(status) ? "查找失败" : "";
		target.setText(message);
		target.setVisibility(message.isEmpty() ? View.GONE : View.VISIBLE);
		if (mainPanel != null) relayoutFloating(mainPanel);
	}

    private void showSettings() {
        View panel = LayoutInflater.from(host.getContext()).inflate(R.layout.lolib_sheet_find_settings, null);
        LolibSettingsSwitch caseSensitiveSwitch = panel.findViewById(R.id.find_opt_case_sensitive);
        LolibSettingsSwitch wholeWordSwitch = panel.findViewById(R.id.find_opt_whole_word);
        ImageButton back = panel.findViewById(R.id.find_settings_back);

        caseSensitiveSwitch.setCheckedSilent(caseSensitive);
        wholeWordSwitch.setCheckedSilent(wholeWord);

        caseSensitiveSwitch.setOnCheckedChangeListener((buttonView, isChecked) -> {
            caseSensitive = isChecked;
            pushOptionsToBridge();
        });
        wholeWordSwitch.setOnCheckedChangeListener((buttonView, isChecked) -> {
            wholeWord = isChecked;
            pushOptionsToBridge();
        });
        back.setOnClickListener(v -> dismissSettings());

        settingsPanel = panel;
        if (floatingDialog != null) floatingDialog.hide();
        if (mainDialog != null) mainDialog.hide();
        floatingSettingsDialog = BottomSheetAnchorHelper.isLandscape(host.getContext())
                ? showFloatingDialog(panel) : showPortraitFindDialog(panel);
    }

    private void dismissSettings() {
        if (floatingDialog != null) floatingDialog.show();
        if (mainDialog != null) mainDialog.show();
        if (settingsDialog != null) {
            settingsDialog.dismiss();
            settingsDialog = null;
        }
        if (floatingSettingsDialog != null) {
            floatingSettingsDialog.dismiss();
            floatingSettingsDialog = null;
        }
    }

    private void runFindAction(String js) {
		if (searchStatusView != null) searchStatusView.setVisibility(View.GONE);
		if (replaceSearchStatusView != null) replaceSearchStatusView.setVisibility(View.GONE);
        pushOptionsToBridge();
        host.runFindBridge(js);
    }

    private void runReplaceNavigation(String js) {
        host.ensureEditModeThen(() -> {
			if (searchStatusView != null) searchStatusView.setVisibility(View.GONE);
			if (replaceSearchStatusView != null) replaceSearchStatusView.setVisibility(View.GONE);
            pushOptionsToBridge();
            host.runFindBridge(js);
        });
    }

    private void runReplaceAction(String js, boolean replaceAll, boolean hasQuery) {
        host.ensureEditModeThen(() -> {
            pushOptionsToBridge();
            host.runFindBridge(js);
            if (hasQuery) {
                host.onFindReplaceEditDispatched(replaceAll);
            }
        });
    }

    private void mirrorQueryField(EditText source, EditText target) {
        CharSequence sourceText = source.getText() == null ? "" : source.getText();
        if (TextUtils.equals(sourceText, target.getText())) {
            return;
        }
        syncingQueryFields = true;
        try {
            target.setText(sourceText);
        } finally {
            syncingQueryFields = false;
        }
    }

    private void pushOptionsToBridge() {
        host.runFindBridge(
                "AndroidFindReplaceBridge.setOptions({"
                        + "caseSensitive:" + caseSensitive + ","
                        + "wholeWord:" + wholeWord
                        + "})");
    }

    private String buildFindJs(EditText queryField) {
        String query = escapeJs(queryField.getText() == null ? "" : queryField.getText().toString().trim());
        return "AndroidFindReplaceBridge.find('" + query + "')";
    }

    private String buildPreviousFindJs(EditText queryField) {
        String query = escapeJs(queryField.getText() == null ? "" : queryField.getText().toString().trim());
        return "AndroidFindReplaceBridge.findPrevious('" + query + "')";
    }

    private String buildReplaceJs(EditText queryField, EditText withField, boolean replaceAll) {
        String query = escapeJs(queryField.getText() == null ? "" : queryField.getText().toString().trim());
        String with = escapeJs(withField.getText() == null ? "" : withField.getText().toString());
        return "AndroidFindReplaceBridge.replaceForQuery('"
                + query + "','" + with + "'," + replaceAll + ")";
    }

    private static boolean hasText(EditText field) {
        return field != null
                && field.getText() != null
                && !field.getText().toString().trim().isEmpty();
    }

    private static String escapeJs(String value) {
        return value
                .replace("\\", "\\\\")
                .replace("'", "\\'")
                .replace("\n", "\\n")
                .replace("\r", "");
    }

    private static void styleTab(TextView tab, boolean active) {
        tab.setBackgroundResource(active
                ? R.drawable.lolib_bg_find_segment_active
                : R.drawable.lolib_bg_find_segment_inactive);
        tab.setTextColor(active ? 0xFF101010 : 0xFF6A6A6A);
    }

    /** 依据输入框是否有文字，动态切换按钮文字色与输入框边框色（Figma 空态灰 / 有输入深）。 */
    private void refreshStateColors() {
        boolean hasQuery = hasText(findQueryView) || hasText(replaceQueryView);
        if (findPrevView != null) {
            findPrevView.setTextColor(hasText(findQueryView) ? 0xFF101010 : 0xFFCCCCCC);
        }
        if (findNextView != null) {
            findNextView.setTextColor(hasText(findQueryView) ? 0xFF101010 : 0xFFCCCCCC);
        }
        if (replacePrevView != null) {
            replacePrevView.setTextColor(hasQuery ? 0xFF101010 : 0xFFCCCCCC);
        }
        if (replaceNextView != null) {
            replaceNextView.setTextColor(hasQuery ? 0xFF101010 : 0xFFCCCCCC);
        }
        if (replaceAllView != null) {
            replaceAllView.setTextColor(hasQuery ? 0xFF101010 : 0xFFCCCCCC);
        }
        // 替换主按钮固定蓝底白字（Figma 26359 主操作）
        if (replaceOneView != null) {
            replaceOneView.setTextColor(0xFFFFFFFF);
            replaceOneView.setBackgroundResource(R.drawable.lolib_bg_find_replace_primary);
        }
        setInputFieldBorder(findQueryView, hasText(findQueryView));
        setInputFieldBorder(replaceQueryView, hasText(replaceQueryView));
        setInputFieldBorder(replaceWithView, hasText(replaceWithView));
    }

    private void setInputFieldBorder(EditText field, boolean hasText) {
        if (field == null || field.getBackground() == null) {
            return;
        }
        try {
            android.graphics.drawable.GradientDrawable drawable =
                    (android.graphics.drawable.GradientDrawable) field.getBackground();
            drawable.setStroke(Math.max(1, host.dpToPx(1)), hasText ? 0xFF101010 : 0xFFD8D8D8);
        } catch (ClassCastException ignored) {
        }
    }

    /**
     * 主弹窗高度取「查找 / 替换」两 tab 各自测量后的较大值（避免双 panel 叠测偏高）。
     */
    private int measureMainPanelHeightPx(View panel) {
        int findHeight = measureWithTabVisibility(panel, View.VISIBLE, View.GONE);
        int replaceHeight = measureWithTabVisibility(panel, View.GONE, View.VISIBLE);
        return Math.max(findHeight, replaceHeight);
    }

    private int measureWithTabVisibility(View panel, int findVisibility, int replaceVisibility) {
        View findPanel = panel.findViewById(R.id.find_panel_find);
        View replacePanel = panel.findViewById(R.id.find_panel_replace);
        int findVis = findPanel != null ? findPanel.getVisibility() : View.VISIBLE;
        int replaceVis = replacePanel != null ? replacePanel.getVisibility() : View.GONE;
        if (findPanel != null) {
            findPanel.setVisibility(findVisibility);
        }
        if (replacePanel != null) {
            replacePanel.setVisibility(replaceVisibility);
        }
        try {
            return measurePanelHeightPx(panel);
        } finally {
            if (findPanel != null) {
                findPanel.setVisibility(findVis);
            }
            if (replacePanel != null) {
                replacePanel.setVisibility(replaceVis);
            }
        }
    }

    private int measurePanelHeightPx(View panel) {
        int screenWidth = host.getContext().getResources().getDisplayMetrics().widthPixels;
        int widthSpec = View.MeasureSpec.makeMeasureSpec(screenWidth, View.MeasureSpec.EXACTLY);
        int heightSpec = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
        panel.measure(widthSpec, heightSpec);
        return Math.max(panel.getMeasuredHeight(), 1);
    }

    private void installKeyboardLift(EditText... fields) {
        View.OnFocusChangeListener listener = (v, hasFocus) -> {
            if (!hasFocus) {
                return;
            }
            BottomSheetDialog dialog = mainDialog != null ? mainDialog : settingsDialog;
            if (dialog != null) {
                BottomSheetAnchorHelper.requestInsetsRefresh(dialog);
            }
        };
        for (EditText field : fields) {
            if (field != null) {
                field.setOnFocusChangeListener(listener);
            }
        }
    }

    private void expandMainSheet(BottomSheetDialog dialog, View contentRoot) {
        int measured = measureMainPanelHeightPx(contentRoot);
        portraitSheetTargetHeightPx = measured;
        expandPortraitSheet(dialog, contentRoot, measured);
    }

    private void expandSettingsSheet(BottomSheetDialog dialog, View contentRoot) {
        int measured = measurePanelHeightPx(contentRoot);
        int target = portraitSheetTargetHeightPx > 0 ? portraitSheetTargetHeightPx : measured;
        expandPortraitSheet(dialog, contentRoot, target);
    }

    private void expandPortraitSheet(BottomSheetDialog dialog, View contentRoot, int measuredHeight) {
        if (dialog == null || contentRoot == null) {
            return;
        }
        BottomSheetStyleHelper.applyFigmaPanel(dialog, contentRoot, host.dpToPx(28));
        int screenHeight = host.getContext().getResources().getDisplayMetrics().heightPixels;
        int maxHeight = Math.round(screenHeight * 0.92f);
        int targetHeight = Math.min(Math.max(measuredHeight, 1), maxHeight);

        BottomSheetAnchorHelper.Options options = new BottomSheetAnchorHelper.Options();
        options.logTag = "FindReplaceSheet";
        options.draggable = false;
        options.applyNavBarPadding = false;
        options.internalBottomDesignPadPx = contentRoot.getResources()
                .getDimensionPixelSize(org.libreoffice.androidlib.R.dimen.lolib_function_sheet_bottom_pad);
        BottomSheetAnchorHelper.clearAppliedHeight(dialog);
        BottomSheetAnchorHelper.expandFixed(dialog, targetHeight, options);

        FrameLayout bottomSheet = dialog.findViewById(com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet != null && bottomSheet.getChildCount() > 0) {
            View root = bottomSheet.getChildAt(0);
            ViewGroup.LayoutParams params = root.getLayoutParams();
            if (params != null) {
                params.height = ViewGroup.LayoutParams.WRAP_CONTENT;
                root.setLayoutParams(params);
            }
        }
    }

    private static class SimpleTextWatcher implements TextWatcher {
        private final Runnable onChange;

        SimpleTextWatcher(Runnable onChange) {
            this.onChange = onChange;
        }

        @Override
        public void beforeTextChanged(CharSequence s, int start, int count, int after) {
        }

        @Override
        public void onTextChanged(CharSequence s, int start, int before, int count) {
            onChange.run();
        }

        @Override
        public void afterTextChanged(Editable s) {
        }
    }
}
