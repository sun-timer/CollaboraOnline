package org.libreoffice.androidlib;

import android.app.AlertDialog;
import android.app.Dialog;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.util.Log;
import android.text.Editable;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.LayoutInflater;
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
    private Dialog floatingDialog;
    private Dialog floatingSettingsDialog;
    private boolean replaceTabActive = false;
    /** 编辑模式才有替换；预览只查找。 */
    private boolean replaceEnabled = false;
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

    public boolean isShowing() {
        return (floatingDialog != null && floatingDialog.isShowing())
                || (floatingSettingsDialog != null && floatingSettingsDialog.isShowing())
                || (mainDialog != null && mainDialog.isShowing())
                || (settingsDialog != null && settingsDialog.isShowing());
    }

    public void show() {
        dismiss();
        host.hideKeyboardForBottomSheet();
        replaceEnabled = host.isEditModeActive();
        View panel = LayoutInflater.from(host.getContext()).inflate(R.layout.lolib_sheet_find_replace, null);
        mainPanel = panel;
        bindMainPanel(panel);
        floatingDialog = showBottomFindDialog(panel);
    }

    public void onConfigurationChanged() {
        reflowFindWindow(floatingDialog, mainPanel);
        reflowFindWindow(floatingSettingsDialog, settingsPanel);
    }

    private void reflowFindWindow(Dialog dialog, View panel) {
        if (dialog == null || !dialog.isShowing() || dialog.getWindow() == null || panel == null) return;
        boolean landscape = BottomSheetAnchorHelper.isLandscape(host.getContext());
        adaptFindContent(panel, landscape);
        ViewCompat.requestApplyInsets(dialog.getWindow().getDecorView());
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
                        host.dpToPx(344), host.dpToPx(48), Gravity.CENTER);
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
        final CharSequence queryHint;
        final java.util.List<View> children = new java.util.ArrayList<>();
        final java.util.List<LinearLayout.LayoutParams> original = new java.util.ArrayList<>();
        SectionLayoutState(LinearLayout section) {
            this.section = section;
            queryHint = ((EditText) section.getChildAt(0)).getHint();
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
            boolean replaceFields = section.getId() == R.id.find_panel_replace;
            if (replaceFields) {
                EditText query = (EditText) children.get(0);
                boolean compact = landscape && host.getContext().getResources()
                        .getConfiguration().screenWidthDp < 750;
                query.setHint(compact ? "查找内容" : queryHint);
                ViewGroup actions = (ViewGroup) children.get(children.size() - 1);
                for (int i = 0; i < actions.getChildCount(); i++) {
                    TextView action = (TextView) actions.getChildAt(i);
                    LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) action.getLayoutParams();
                    lp.weight = landscape ? action.getPaint().measureText(action.getText().toString())
                            + host.dpToPx(14) : 1f;
                    action.setLayoutParams(lp);
                }
            }
            if (!landscape) {
                for (int i = 0; i < children.size(); i++) section.addView(children.get(i), original.get(i));
                return;
            }
            LinearLayout fields = new LinearLayout(host.getContext());
            fields.setOrientation(LinearLayout.HORIZONTAL);
            LinearLayout.LayoutParams fieldsParams = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, replaceFields ? 1.05f : 2f);
            fieldsParams.setMarginEnd(host.dpToPx(12));
            LinearLayout inputs = new LinearLayout(host.getContext());
            inputs.setOrientation(LinearLayout.VERTICAL);
            inputs.addView(fields, new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
            section.addView(inputs, fieldsParams);
            for (int i = 0; i < children.size(); i++) {
                View child = children.get(i);
                if (i == children.size() - 1) {
                    section.addView(child, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
                } else if (child == searchStatusView || child == replaceSearchStatusView) {
                    // Search feedback is a separate line, not another input column.
                    inputs.addView(child, new LinearLayout.LayoutParams(original.get(i)));
                } else {
                    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(original.get(i));
                    lp.width = 0; lp.weight = 1;
                    lp.topMargin = 0;
                    lp.setMarginStart(i == 0 ? 0 : host.dpToPx(8));
                    fields.addView(child, lp);
                }
            }
        }
    }

    public void dismiss() {
        host.runFindBridge("AndroidFindReplaceBridge.cancelPending()");
        dismissSettings();
        portraitSheetTargetHeightPx = 0;
        if (floatingDialog != null) {
            floatingDialog.dismiss();
            floatingDialog = null;
        }
        if (mainDialog != null) {
            mainDialog.dismiss();
            mainDialog = null;
        }
    }

    private Dialog showBottomFindDialog(View panel) {
        Dialog dialog = new Dialog(host.getContext(), android.R.style.Theme_Translucent_NoTitleBar);
        dialog.setCancelable(false);
        dialog.setCanceledOnTouchOutside(false);

        FrameLayout root = new FrameLayout(host.getContext());
        root.setClipToPadding(false);
        root.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        android.widget.ScrollView scroll = new android.widget.ScrollView(host.getContext());
        scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        scroll.setPadding(0, host.dpToPx(24), 0, 0);
        scroll.setClipToPadding(false);
        panel.setBackgroundResource(R.drawable.lolib_bg_find_bottom_panel);
        adaptFindContent(panel, BottomSheetAnchorHelper.isLandscape(host.getContext()));
        scroll.addView(panel, new android.widget.ScrollView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        FrameLayout.LayoutParams scrollLp = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM);
        root.addView(scroll, scrollLp);
        panel.post(() -> SheetShadowHelper.install(panel));

        dialog.setContentView(root);
        Window window = dialog.getWindow();
        if (window != null) {
            androidx.core.view.WindowCompat.setDecorFitsSystemWindows(window, false);
            window.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            window.addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN);
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING
                    | WindowManager.LayoutParams.SOFT_INPUT_STATE_UNCHANGED);
            window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P) {
                WindowManager.LayoutParams attrs = window.getAttributes();
                attrs.layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
                window.setAttributes(attrs);
            }
            SystemUiHelper.applyDialogChrome(dialog);
        }
        dialog.show();
        if (window != null) {
            View decor = window.getDecorView();
            ViewCompat.setOnApplyWindowInsetsListener(decor, (v, insets) -> {
                androidx.core.graphics.Insets safe = insets.getInsets(
                        WindowInsetsCompat.Type.systemBars() | WindowInsetsCompat.Type.displayCutout());
                int imeBottom = insets.isVisible(WindowInsetsCompat.Type.ime())
                        ? insets.getInsets(WindowInsetsCompat.Type.ime()).bottom : 0;
                int bottomPad = Math.max(safe.bottom, imeBottom);
                int topPad = safe.top + host.dpToPx(12);
                if (root.getPaddingLeft() != safe.left
                        || root.getPaddingTop() != topPad
                        || root.getPaddingRight() != safe.right
                        || root.getPaddingBottom() != bottomPad) {
                    root.setPadding(safe.left, topPad, safe.right, bottomPad);
                }
                adaptFindContent(panel, BottomSheetAnchorHelper.isLandscape(host.getContext()));
                return WindowInsetsCompat.CONSUMED;
            });
            ViewCompat.requestApplyInsets(decor);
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
        floatingSettingsDialog = showBottomFindDialog(panel);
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
