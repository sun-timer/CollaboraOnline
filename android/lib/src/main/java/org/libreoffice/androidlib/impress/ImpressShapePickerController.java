package org.libreoffice.androidlib.impress;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.view.ContextThemeWrapper;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.coordinatorlayout.widget.CoordinatorLayout;
import androidx.core.widget.NestedScrollView;

import com.google.android.material.bottomsheet.BottomSheetDialog;

import org.libreoffice.androidlib.BottomSheetAnchorHelper;
import androidx.annotation.StyleRes;

import org.libreoffice.androidlib.R;
import org.libreoffice.androidlib.ai.AiDialogHelper;

/**
 * Impress 插入形状选择器：全高 BottomSheet，分块展示 197 个形状图标。
 */
public class ImpressShapePickerController {
    private static final String TAG = "ImpressShapePicker";
    private static final float SHEET_HEIGHT_RATIO = 0.92f;
    private static final int GRID_COLS = 6;
    private static final int ROW_HEIGHT_DP = 48;
    private static final int ICON_SIZE_DP = 32;
    private static final int GRID_H_PAD_DP = 8;
    private static final int GRID_V_PAD_DP = 8;
    private static final int GRID_ROW_GAP_DP = 4;
    private static final int COLOR_SECTION = Color.parseColor("#101010");
    private static final float SECTION_TITLE_SP = 16f;

    public interface Host {
        android.content.Context getContext();

        int dpToPx(int dp);

        int getBottomChromeHeightPx();

        void executeUnoCommand(String command);

        void runAfterDismiss(Runnable action);
    }

    private final Host host;
    private final @StyleRes int themeResId;
    private BottomSheetDialog dialog;
    private Context shapeThemedContext;

    public ImpressShapePickerController(Host host) {
        this(host, R.style.LolibShapePickerThemeWriter);
    }

    public ImpressShapePickerController(Host host, @StyleRes int themeResId) {
        this.host = host;
        this.themeResId = themeResId;
    }

    public void show() {
        if (dialog != null && dialog.isShowing()) {
            return;
        }
        shapeThemedContext = new ContextThemeWrapper(host.getContext(), themeResId);
        View panel = LayoutInflater.from(shapeThemedContext)
                .inflate(R.layout.lolib_sheet_impress_shape_picker, null, false);

        ImageButton backBtn = panel.findViewById(R.id.impress_shape_picker_back);
        if (backBtn != null) {
            backBtn.setOnClickListener(v -> dismiss());
        }

        LinearLayout content = panel.findViewById(R.id.impress_shape_picker_content);
        if (content != null) {
            buildShapeSections(content);
        }

        dialog = new BottomSheetDialog(shapeThemedContext);
        dialog.setContentView(panel);
        AiDialogHelper.applyCloseOnlyDismiss(dialog);
        dialog.setOnDismissListener(d -> dialog = null);
        dialog.setOnShowListener(d -> expandSheet(panel));
        dialog.show();
        AiDialogHelper.applyNoDimScrim(dialog);
        Log.i(TAG, "shape_picker_show sections=" + ImpressShapeCatalog.SECTIONS.length);
    }

    public void dismiss() {
        if (dialog != null) {
            dialog.dismiss();
            dialog = null;
            shapeThemedContext = null;
        }
    }

    private Context pickerContext() {
        return shapeThemedContext != null ? shapeThemedContext : host.getContext();
    }

    public boolean isShowing() {
        return dialog != null && dialog.isShowing();
    }

    /** 横竖屏切换后重算 BottomSheet 高度比例。 */
    public void onConfigurationChanged() {
        if (dialog == null || !dialog.isShowing()) {
            return;
        }
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet != null && bottomSheet.getChildCount() > 0) {
            View panel = bottomSheet.getChildAt(0);
            bottomSheet.post(() -> expandSheet(panel));
        }
    }

    private void expandSheet(View panel) {
        FrameLayout bottomSheet = dialog.findViewById(
                com.google.android.material.R.id.design_bottom_sheet);
        if (bottomSheet == null) {
            return;
        }
        bottomSheet.setBackgroundResource(R.drawable.lolib_bg_calc_bottom_sheet);
        BottomSheetAnchorHelper.Options options = BottomSheetAnchorHelper.overlayDocumentSheetOptions(
                pickerContext(), "ImpressShapePicker");
        options.draggable = false;
        BottomSheetAnchorHelper.expandRatio(dialog, SHEET_HEIGHT_RATIO, options);
    }

    private void buildShapeSections(LinearLayout root) {
        root.removeAllViews();
        for (int s = 0; s < ImpressShapeCatalog.SECTIONS.length; s++) {
            ImpressShapeCatalog.Section section = ImpressShapeCatalog.SECTIONS[s];
            root.addView(createSectionLabel(section.title));
            root.addView(createShapeGrid(section.entries));
        }
    }

    private TextView createSectionLabel(String title) {
        TextView label = new TextView(pickerContext());
        label.setText(title);
        label.setTextColor(COLOR_SECTION);
        label.setTextSize(TypedValue.COMPLEX_UNIT_SP, SECTION_TITLE_SP);
        label.setTypeface(null, Typeface.NORMAL);
        int hPad = host.dpToPx(16);
        label.setPadding(hPad, host.dpToPx(16), hPad, host.dpToPx(8));
        return label;
    }

    private View createShapeGrid(ImpressShapeCatalog.Entry[] entries) {
        LinearLayout card = new LinearLayout(pickerContext());
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.lolib_bg_function_card_figma);
        int hPad = host.dpToPx(GRID_H_PAD_DP);
        int vPad = host.dpToPx(GRID_V_PAD_DP);
        card.setPadding(hPad, vPad, hPad, vPad);

        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        int sideMargin = host.dpToPx(16);
        cardLp.setMarginStart(sideMargin);
        cardLp.setMarginEnd(sideMargin);
        cardLp.bottomMargin = host.dpToPx(8);
        card.setLayoutParams(cardLp);

        int rowHeight = host.dpToPx(ROW_HEIGHT_DP);
        int iconSize = host.dpToPx(ICON_SIZE_DP);
        int rowGap = host.dpToPx(GRID_ROW_GAP_DP);
        LinearLayout row = null;

        for (int i = 0; i < entries.length; i++) {
            if (i % GRID_COLS == 0) {
                row = new LinearLayout(pickerContext());
                row.setOrientation(LinearLayout.HORIZONTAL);
                row.setGravity(Gravity.CENTER_VERTICAL);
                if (i > 0) {
                    LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT, rowHeight);
                    rowLp.topMargin = rowGap;
                    row.setLayoutParams(rowLp);
                } else {
                    row.setLayoutParams(new LinearLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT, rowHeight));
                }
                card.addView(row);
            }
            ImpressShapeCatalog.Entry entry = entries[i];
            FrameLayout cell = new FrameLayout(pickerContext());
            LinearLayout.LayoutParams cellLp = new LinearLayout.LayoutParams(0, rowHeight, 1f);
            cell.setLayoutParams(cellLp);
            if (entry != null) {
                cell.setForeground(pickerContext().getDrawable(android.R.drawable.list_selector_background));

                ImageView icon = new ImageView(pickerContext());
                icon.setImageResource(getShapeIconResource(entry));
                icon.setImageTintList(null);
                icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                FrameLayout.LayoutParams iconLp = new FrameLayout.LayoutParams(iconSize, iconSize);
                iconLp.gravity = Gravity.CENTER;
                cell.addView(icon, iconLp);

                cell.setOnClickListener(v -> onShapeSelected(entry));
            }
            if (row != null) {
                row.addView(cell);
            }
        }
        int remainder = entries.length % GRID_COLS;
        if (remainder != 0 && row != null) {
            for (int p = remainder; p < GRID_COLS; p++) {
                View placeholder = new View(pickerContext());
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, rowHeight, 1f);
                placeholder.setLayoutParams(lp);
                row.addView(placeholder);
            }
        }
        return card;
    }

    /** The shared PNGs retain Writer colors; use the Figma geometry with Impress colors here. */
    private int getShapeIconResource(ImpressShapeCatalog.Entry entry) {
        if (themeResId != R.style.LolibShapePickerThemeImpress) {
            return entry.iconResId;
        }
        switch (entry.index) {
            case 12: return R.drawable.lolib_ic_shape_theme_012;
            case 13: return R.drawable.lolib_ic_shape_theme_013;
            case 14: return R.drawable.lolib_ic_shape_theme_014;
            case 15: return R.drawable.lolib_ic_shape_theme_015;
            case 16: return R.drawable.lolib_ic_shape_theme_016;
            case 17: return R.drawable.lolib_ic_shape_theme_017;
            case 18: return R.drawable.lolib_ic_shape_theme_018;
            case 19: return R.drawable.lolib_ic_shape_theme_019;
            case 24: return R.drawable.lolib_ic_shape_theme_024;
            case 25: return R.drawable.lolib_ic_shape_theme_025;
            case 26: return R.drawable.lolib_ic_shape_theme_026;
            case 27: return R.drawable.lolib_ic_shape_theme_027;
            case 28: return R.drawable.lolib_ic_shape_theme_028;
            case 29: return R.drawable.lolib_ic_shape_theme_029;
            case 30: return R.drawable.lolib_ic_shape_theme_030;
            case 31: return R.drawable.lolib_ic_shape_theme_031;
            case 32: return R.drawable.lolib_ic_shape_theme_032;
            case 33: return R.drawable.lolib_ic_shape_theme_033;
            case 34: return R.drawable.lolib_ic_shape_theme_034;
            case 35: return R.drawable.lolib_ic_shape_theme_035;
            default: return entry.iconResId;
        }
    }

    private void onShapeSelected(ImpressShapeCatalog.Entry entry) {
        Log.i(TAG, "shape_selected index=" + entry.index + " cmd=" + entry.unoCommand);
        dismiss();
        host.runAfterDismiss(() -> host.executeUnoCommand(entry.unoCommand));
    }
}
