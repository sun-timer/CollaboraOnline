package org.libreoffice.androidlib.calc;

import android.graphics.Color;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.libreoffice.androidlib.R;
import org.libreoffice.androidlib.impress.ImpressSubpageHeader;

/**
 * Calc 功能面板 — 颜色二级页（字体 / 背景 / 边框，24 + 12 色块，6 列网格）。
 * 交互与 Impress {@link org.libreoffice.androidlib.impress.ImpressSolidColorPickerController} 对齐：
 * 勾选表示选中，选色后不自动关闭。
 */
public final class CalcFontColorPickerController {

    private static final String TAG = "CalcColorPicker";
    private static final int GRID_COLS = 6;
    private static final int SWATCH_SIZE_DP = 32;
    private static final int GRID_PAD_DP = 12;
    private static final int ROW_GAP_DP = 20;
    private static final int BLOCK_GAP_DP = 12;
    private static final int CONTENT_SIDE_PAD_DP = 16;

    public interface Host {
        android.content.Context getContext();

        int dpToPx(int dp);

        Integer getSelectedIndex();

        void onColorSelected(int index, int rgb);

        void onBack();
    }

    private final Host host;
    private Integer selectedIndex;
    private ImageView automaticColorCheck;
    private final View[][] checkViews = new View[CalcFontColorCatalog.BLOCKS.length][];

    public CalcFontColorPickerController(Host host) {
        this.host = host;
        this.selectedIndex = host.getSelectedIndex();
    }

    public View buildRootView(String title) {
        return buildRootView(title, false);
    }

    public View buildRootView(String title, boolean showAutomaticColor) {
        return buildRootView(title, showAutomaticColor ? "自动颜色" : null);
    }

    public View buildRootView(String title, String emptyColorLabel) {
        LinearLayout root = new LinearLayout(host.getContext());
        root.setOrientation(LinearLayout.VERTICAL);
        root.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT));

        root.addView(ImpressSubpageHeader.create(
                host.getContext(), host::dpToPx, title, v -> host.onBack()));
        root.addView(ImpressSubpageHeader.createDivider(host.getContext()));

        if (emptyColorLabel != null) {
            root.addView(createAutomaticColorRow(emptyColorLabel));
        }

        ScrollView scroll = new ScrollView(host.getContext());
        scroll.setFillViewport(true);
        LinearLayout content = new LinearLayout(host.getContext());
        content.setOrientation(LinearLayout.VERTICAL);
        int sidePad = host.dpToPx(CONTENT_SIDE_PAD_DP);
        content.setPadding(sidePad, host.dpToPx(20), sidePad, host.dpToPx(16));

        for (int b = 0; b < CalcFontColorCatalog.BLOCKS.length; b++) {
            if (b > 0) {
                View gap = new View(host.getContext());
                content.addView(gap, new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, host.dpToPx(BLOCK_GAP_DP)));
            }
            content.addView(createColorBlock(b, CalcFontColorCatalog.BLOCKS[b].entries));
        }
        scroll.addView(content, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));
        root.addView(scroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        return root;
    }

    private View createAutomaticColorRow(String labelText) {
        LinearLayout row = new LinearLayout(host.getContext());
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(host.dpToPx(24), 0, host.dpToPx(24), 0);
        row.setMinimumHeight(host.dpToPx(56));
        ImageView automaticIcon = new ImageView(host.getContext());
        automaticIcon.setImageResource(R.drawable.lolib_ic_figma_automatic_color);
        automaticIcon.setScaleType(ImageView.ScaleType.FIT_CENTER);
        LinearLayout.LayoutParams iconLp = new LinearLayout.LayoutParams(
                host.dpToPx(32), host.dpToPx(32));
        iconLp.setMarginEnd(host.dpToPx(8));
        row.addView(automaticIcon, iconLp);
        TextView label = new TextView(host.getContext());
        label.setText(labelText);
        label.setTextColor(Color.parseColor("#202124"));
        label.setTextSize(16);
        row.addView(label, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        automaticColorCheck = new ImageView(host.getContext());
        automaticColorCheck.setImageResource(R.drawable.lolib_ic_figma_option_check);
        automaticColorCheck.setScaleType(ImageView.ScaleType.FIT_CENTER);
        automaticColorCheck.setVisibility(Integer.valueOf(-1).equals(selectedIndex) ? View.VISIBLE : View.GONE);
        row.addView(automaticColorCheck, new LinearLayout.LayoutParams(host.dpToPx(16), host.dpToPx(16)));
        row.setOnClickListener(v -> {
            selectedIndex = -1;
            refreshSelectionUi();
            host.onColorSelected(-1, -1);
        });
        return row;
    }

    private View createColorBlock(int blockIndex, CalcFontColorCatalog.Entry[] entries) {
        LinearLayout card = new LinearLayout(host.getContext());
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.lolib_bg_function_card_figma);
        int pad = host.dpToPx(GRID_PAD_DP);
        card.setPadding(pad, pad, pad, pad);

        checkViews[blockIndex] = new View[entries.length];
        int swatchSize = host.dpToPx(SWATCH_SIZE_DP);
        int rowGap = host.dpToPx(ROW_GAP_DP);
        card.setClipChildren(true);
        card.setClipToPadding(true);
        LinearLayout row = null;

        for (int i = 0; i < entries.length; i++) {
            if (i % GRID_COLS == 0) {
                row = new LinearLayout(host.getContext());
                row.setOrientation(LinearLayout.HORIZONTAL);
                row.setGravity(Gravity.CENTER_VERTICAL);
                row.setClipChildren(true);
                LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, swatchSize);
                if (i > 0) {
                    rowLp.topMargin = rowGap;
                }
                row.setLayoutParams(rowLp);
                card.addView(row);
            }
            CalcFontColorCatalog.Entry entry = entries[i];
            FrameLayout cell = createColorCell(entry);
            checkViews[blockIndex][i] = cell.findViewWithTag("check");
            LinearLayout.LayoutParams cellLp = new LinearLayout.LayoutParams(0, swatchSize, 1f);
            cellLp.gravity = Gravity.CENTER_HORIZONTAL;
            cell.setLayoutParams(cellLp);
            cell.setOnClickListener(v -> onColorClicked(entry));
            if (row != null) {
                row.addView(cell);
            }
        }
        int remainder = entries.length % GRID_COLS;
        if (remainder != 0 && row != null) {
            for (int p = remainder; p < GRID_COLS; p++) {
                View placeholder = new View(host.getContext());
                row.addView(placeholder, new LinearLayout.LayoutParams(0, swatchSize, 1f));
            }
        }
        return card;
    }

    private FrameLayout createColorCell(CalcFontColorCatalog.Entry entry) {
        FrameLayout cell = new FrameLayout(host.getContext());
        boolean selected = selectedIndex != null && selectedIndex == entry.index;

        ImageView icon = new ImageView(host.getContext());
        icon.setImageResource(entry.iconResId);
        icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
        int swatchSize = host.dpToPx(SWATCH_SIZE_DP);
        FrameLayout.LayoutParams iconLp = new FrameLayout.LayoutParams(swatchSize, swatchSize);
        iconLp.gravity = Gravity.CENTER;
        cell.addView(icon, iconLp);

        ImageView check = new ImageView(host.getContext());
        check.setTag("check");
        check.setImageResource(R.drawable.lolib_ic_impress_solid_color_check);
        check.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        check.setImageTintList(android.content.res.ColorStateList.valueOf(
                isLightSwatch(entry.rgb) ? Color.parseColor("#333333") : Color.WHITE));
        check.setVisibility(selected ? View.VISIBLE : View.GONE);
        FrameLayout.LayoutParams checkLp = new FrameLayout.LayoutParams(
                host.dpToPx(16), host.dpToPx(16), Gravity.CENTER);
        cell.addView(check, checkLp);
        return cell;
    }

    private void onColorClicked(CalcFontColorCatalog.Entry entry) {
        selectedIndex = entry.index;
        refreshSelectionUi();
        Log.i(TAG, "color_selected index=" + entry.index
                + " rgb=#" + Integer.toHexString(entry.rgb).toUpperCase());
        host.onColorSelected(entry.index, entry.rgb);
    }

    private void refreshSelectionUi() {
        if (automaticColorCheck != null) {
            automaticColorCheck.setVisibility(Integer.valueOf(-1).equals(selectedIndex) ? View.VISIBLE : View.GONE);
        }
        for (int b = 0; b < CalcFontColorCatalog.BLOCKS.length; b++) {
            CalcFontColorCatalog.Entry[] entries = CalcFontColorCatalog.BLOCKS[b].entries;
            View[] checks = checkViews[b];
            if (checks == null) {
                continue;
            }
            for (int i = 0; i < entries.length; i++) {
                View check = checks[i];
                if (check == null) {
                    continue;
                }
                boolean selected = selectedIndex != null && selectedIndex == entries[i].index;
                check.setVisibility(selected ? View.VISIBLE : View.GONE);
            }
        }
    }

    private static boolean isLightSwatch(int rgb) {
        int r = (rgb >> 16) & 0xFF;
        int g = (rgb >> 8) & 0xFF;
        int b = rgb & 0xFF;
        return (0.299 * r + 0.587 * g + 0.114 * b) > 186;
    }
}
