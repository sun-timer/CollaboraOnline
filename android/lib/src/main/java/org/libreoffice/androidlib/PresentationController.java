package org.libreoffice.androidlib;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.os.Build;
import android.provider.OpenableColumns;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.PopupWindow;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.Space;
import android.widget.TextView;
import android.widget.Toast;
import androidx.appcompat.app.AppCompatActivity;
import androidx.constraintlayout.widget.ConstraintLayout;
import androidx.core.widget.NestedScrollView;
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader;
import com.tom_roush.pdfbox.pdmodel.PDDocument;
import com.tom_roush.pdfbox.text.PDFTextStripper;
import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import javax.xml.parsers.DocumentBuilder;
import javax.xml.parsers.DocumentBuilderFactory;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.libreoffice.androidlib.ai.AiChatCoordinator;
import org.libreoffice.androidlib.ai.AiDialogHelper;
import org.libreoffice.androidlib.ai.WaiDropdownPopup;
import org.libreoffice.androidlib.template.PptxTemplateFiller;
import org.libreoffice.androidlib.template.TemplateIndex;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.Node;
import org.w3c.dom.NodeList;

/** Shared outline editor, template chooser and PPTX assembler. No document engine is required. */
public abstract class PresentationController {
    private static final String TAG = "PresentationController";
    protected final AppCompatActivity activity;
    private final android.app.Dialog hostDialog;
    private int generation;

    protected PresentationController(AppCompatActivity activity, android.app.Dialog dialog) {
        this.activity = activity;
        this.hostDialog = dialog;
    }

    protected abstract boolean modelReady();
    protected abstract void sendRequest(JSONObject request);
    protected abstract void cancelAiRequest(String id);
    protected abstract void showImpressGenerationSuccessDialog(File file);
    protected abstract void showImpressGenerationErrorDialog(Exception error);
    protected StringBuilder cachedResponse(String id) { return null; }

    protected void hideKeyboard() {
        if (hostDialog == null) return;
        View view = hostDialog.getCurrentFocus();
        if (view != null) {
            activity.getSystemService(android.view.inputmethod.InputMethodManager.class)
                    .hideSoftInputFromWindow(view.getWindowToken(), 0);
        }
    }

    private int dpToPx(int dp) {
        return Math.round(dp * activity.getResources().getDisplayMetrics().density);
    }

    protected void failRequest(String id, String message) {
        if (id.equals(generateActiveRequestId)) {
            handlePptGenerateBatchFailure(message);
        } else if (id.equals(impressOutlineActiveRequestId)) {
            impressOutlineErrorText.setText("大纲生成失败，" + message);
            setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_ERROR);
        }
    }

    protected void returnToOutline() {
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_COMPLETED);
    }

    // ========== Impress PPT 大纲生成弹窗 ==========
    View impressOutlineOverlay;
    View impressOutlinePanel;
    private ViewGroup impressOutlineInputGroup;
    private EditText impressOutlineQuickInput;
    private View impressOutlineDocGroup;
    private View impressOutlineDocUploadZone;
    private View impressOutlineDocEmptyState;
    private View impressOutlineDocSelectedState;
    private TextView impressOutlineDocFileName;
    private EditText impressOutlinePasteInput;
    private View impressOutlineModeCard;
    private TextView impressOutlineModeLabel;
    private TextView impressOutlinePagePill;
    private TextView impressOutlineAudiencePill;
    private TextView impressOutlineStylePill;
    private View impressOutlineGenerateBtn;
    private LinearLayout impressOutlineGeneratingGroup;
    private TextView impressOutlineGeneratingQuery;
    private TextView impressOutlineGeneratingStatus;
    private ImageView impressOutlineGeneratingSpinner;
    private final StringBuilder previewBuffer = new StringBuilder();
    private static final java.util.regex.Pattern SLIDE_TITLE = java.util.regex.Pattern.compile(
            "\"title\"\\s*:\\s*(\"(?:[^\"\\\\]|\\\\.)*\")");

    // Consume only complete JSON title strings, even when a token is split across deltas.
    public void previewOutlineDelta(String id, String delta) {
        if (delta == null || delta.isEmpty()) return;
        activity.runOnUiThread(() -> {
            if (!id.equals(impressOutlineActiveRequestId)
                    || impressOutlineDialogState != IMPRESS_OUTLINE_STATE_GENERATING) return;
            previewBuffer.append(delta);
            if (previewBuffer.length() > 8192) previewBuffer.delete(0, previewBuffer.length() - 8192);
            if (delta.indexOf('"') < 0) return;
            java.util.regex.Matcher match = SLIDE_TITLE.matcher(previewBuffer);
            int consumed = 0;
            while (match.find()) {
                consumed = match.end();
                try {
                    String title = new JSONArray("[" + match.group(1) + "]").getString(0).trim();
                    if (title.isEmpty()) continue;
                    TextView previous = impressOutlinePanel.findViewById(R.id.impress_outline_generating_previous);
                    TextView latest = impressOutlinePanel.findViewById(R.id.impress_outline_generating_latest);
                    if (latest.getVisibility() != View.VISIBLE) {
                        impressOutlineGeneratingQuery.setText(title);
                        continue;
                    }
                    if (latest.length() == 0) {
                        latest.setText(title);
                        continue;
                    }
                    previous.setText(impressOutlineGeneratingQuery.getText());
                    impressOutlineGeneratingQuery.setText(latest.getText());
                    latest.setText(title);
                } catch (JSONException ignored) { /* Wait for the final response parser. */ }
            }
            previewBuffer.delete(0, Math.max(consumed, previewBuffer.length() - 1024));
        });
    }
    private View impressOutlineStopGroup;
    private LinearLayout impressOutlineCompletedGroup;
    private LinearLayout impressOutlineCardContainer;
    private View impressOutlineCopyRow;
    private TextView impressOutlineRegenerateBtn;
    private TextView impressOutlineTemplateBtn;
    private LinearLayout impressOutlineErrorGroup;
    TextView impressOutlineErrorText;
    private TextView impressOutlineErrorRetryBtn;
    private LinearLayout impressOutlineGeneratingPptGroup;
    private TextView impressOutlineGeneratingPptText;
    private TextView impressOutlineGeneratingPptDetail;
    private ProgressBar impressOutlineGeneratingPptProgress;
    private TextView impressOutlineTitle;
    private View impressOutlineBackBtn;
    private LinearLayout impressOutlineTemplateGroup;
    private View impressOutlineTemplateGenerateBtn;
    private TextView impressTemplateStyleFilter;
    private androidx.core.widget.NestedScrollView impressOutlineCompletedScroll;
    private androidx.core.widget.NestedScrollView impressOutlineTemplateScroll;

    String impressOutlineActiveRequestId = "";
    final java.util.Set<String> impressOutlineRequestIds =
            java.util.Collections.newSetFromMap(new java.util.concurrent.ConcurrentHashMap<>());
    private String impressOutlineLastInput = "";
    private String impressOutlineInputType = "quick";
    private String impressOutlineDocFileContent = "";
    private String impressOutlineDocDisplayName = "";
    private String impressCreationTitle = "";
    private int impressOutlinePageIndex = 1;
    private int impressOutlineAudienceIndex = 0;
    private int impressOutlineStyleIndex = 4;
    private int impressOutlineDialogState = IMPRESS_OUTLINE_STATE_INPUT;
    private int impressTemplateStyleFilterIndex = 0;
    private PopupWindow impressOptionPopup;
    private View selectedTemplateCardView;
    private static final String[] IMPRESS_OUTLINE_MODE_LABELS = {"快速生成", "粘贴大纲", "文档生成"};
    private static final String[] IMPRESS_OUTLINE_MODE_TYPES = {"quick", "outline", "document"};
    private static final String[] IMPRESS_OUTLINE_TYPE_KEYS =
            {"cover", "toc", "section_divider", "section", "end"};
    private static final String[] IMPRESS_TEMPLATE_FILTER_IDS =
            {null, "minimalist", "business", "tech", "fresh", "dark", "flat", "retro"};

    private static final int IMPRESS_OUTLINE_STATE_INPUT = 0;
    private static final int IMPRESS_OUTLINE_STATE_GENERATING = 1;
    static final int IMPRESS_OUTLINE_STATE_COMPLETED = 2;
    static final int IMPRESS_OUTLINE_STATE_ERROR = 3;
    public static final int REQUEST_CODE_IMPRESS_PICK_DOC = 9002;
    // ========== Impress PPT 模板选择 + 生成 ==========
    private LinearLayout impressTemplateGridContainer;
    private String selectedTemplateId = "";
    private String pptGenerationTemplateId = "";
    private org.libreoffice.androidlib.template.TemplateIndex templateIndex;

    // PPT generation state
    private static final int IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT = 5;
    private static final int IMPRESS_OUTLINE_STATE_GENERATING_PPT = 4;
    /** 单批失败后额外重试次数（首次 + 2 次重试 = 共 3 次尝试） */
    private static final int PPT_GENERATE_BATCH_MAX_RETRIES = 2;
    private int generateTotalBatches;
    private int generateCurrentBatch;
    private int generateBatchAttempt;
    private int generateFailedBatchCount;
    String generateActiveRequestId = "";
    private org.json.JSONArray impressOutlineSlidesJson; // saved from outline result
    private final Map<Integer, JSONObject> generateAccumulatedByOutlineIndex = new HashMap<>();
    // ========================================================================
    // Impress PPT Outline Generation Dialog
    // ========================================================================

    void setupImpressOutlineDialog() {
        if (hostDialog == null) {
            impressOutlineOverlay = activity.findViewById(R.id.impress_outline_overlay);
            impressOutlinePanel = activity.findViewById(R.id.impress_outline_panel);
        } else {
            impressOutlineOverlay = hostDialog.getWindow().getDecorView();
            impressOutlinePanel = hostDialog.findViewById(R.id.impress_outline_panel);
        }
        if (impressOutlineOverlay == null || impressOutlinePanel == null) {
            return;
        }
        if (hostDialog == null) impressOutlineOverlay.setOnClickListener(v -> dismissImpressOutlineDialog());
        impressOutlinePanel.setClickable(true);
        AiDialogHelper.applyOverlayShadow(impressOutlinePanel);

        impressOutlineInputGroup = impressOutlinePanel.findViewById(R.id.impress_outline_input_group);
        impressOutlineQuickInput = impressOutlinePanel.findViewById(R.id.impress_outline_quick_input);
        impressOutlineDocGroup = impressOutlinePanel.findViewById(R.id.impress_outline_doc_group);
        impressOutlineDocUploadZone = impressOutlinePanel.findViewById(R.id.impress_outline_doc_upload_zone);
        impressOutlineDocEmptyState = impressOutlinePanel.findViewById(R.id.impress_outline_doc_empty_state);
        impressOutlineDocSelectedState = impressOutlinePanel.findViewById(R.id.impress_outline_doc_selected_state);
        impressOutlineDocFileName = impressOutlinePanel.findViewById(R.id.impress_outline_doc_file_name);
        impressOutlinePasteInput = impressOutlinePanel.findViewById(R.id.impress_outline_paste_input);

        impressOutlineModeCard = impressOutlinePanel.findViewById(R.id.impress_outline_mode_card);
        impressOutlineModeLabel = impressOutlinePanel.findViewById(R.id.impress_outline_mode_label);
        impressOutlinePagePill = impressOutlinePanel.findViewById(R.id.impress_outline_page_pill);
        impressOutlineAudiencePill = impressOutlinePanel.findViewById(R.id.impress_outline_audience_pill);
        impressOutlineStylePill = impressOutlinePanel.findViewById(R.id.impress_outline_style_pill);

        impressOutlineGenerateBtn = impressOutlinePanel.findViewById(R.id.impress_outline_generate_btn);
        impressOutlineGeneratingGroup = impressOutlinePanel.findViewById(R.id.impress_outline_generating_group);
        impressOutlineGeneratingQuery = impressOutlinePanel.findViewById(R.id.impress_outline_generating_query);
        impressOutlineGeneratingStatus = impressOutlinePanel.findViewById(R.id.impress_outline_generating_status);
        impressOutlineGeneratingSpinner = impressOutlinePanel.findViewById(R.id.impress_outline_generating_spinner);
        impressOutlineStopGroup = impressOutlinePanel.findViewById(R.id.impress_outline_stop_group);
        impressOutlineCompletedGroup = impressOutlinePanel.findViewById(R.id.impress_outline_completed_group);
        impressOutlineCardContainer = impressOutlinePanel.findViewById(R.id.impress_outline_card_container);
        impressOutlineCopyRow = impressOutlinePanel.findViewById(R.id.impress_outline_copy_row);
        impressOutlineRegenerateBtn = impressOutlinePanel.findViewById(R.id.impress_outline_regenerate_btn);
        impressOutlineTemplateBtn = impressOutlinePanel.findViewById(R.id.impress_outline_template_btn);
        impressOutlineErrorGroup = impressOutlinePanel.findViewById(R.id.impress_outline_error_group);
        impressOutlineErrorText = impressOutlinePanel.findViewById(R.id.impress_outline_error_text);
        impressOutlineErrorRetryBtn = impressOutlinePanel.findViewById(R.id.impress_outline_error_retry_btn);
        impressOutlineGeneratingPptGroup = impressOutlinePanel.findViewById(R.id.impress_outline_generating_ppt_group);
        impressOutlineGeneratingPptText = impressOutlinePanel.findViewById(R.id.impress_outline_generating_ppt_text);
        impressOutlineGeneratingPptDetail = impressOutlinePanel.findViewById(R.id.impress_outline_generating_ppt_detail);
        impressOutlineGeneratingPptProgress = impressOutlinePanel.findViewById(R.id.impress_outline_generating_ppt_progress);
        impressOutlineTitle = impressOutlinePanel.findViewById(R.id.impress_outline_title);
        impressOutlineBackBtn = impressOutlinePanel.findViewById(R.id.impress_outline_back_button);
        impressOutlineTemplateGroup = impressOutlinePanel.findViewById(R.id.impress_outline_template_group);
        impressOutlineTemplateGenerateBtn = impressOutlinePanel.findViewById(R.id.impress_outline_template_generate_btn);
        impressTemplateStyleFilter = impressOutlinePanel.findViewById(R.id.impress_template_style_filter);
        impressOutlineCompletedScroll = impressOutlinePanel.findViewById(R.id.impress_outline_completed_scroll);
        impressOutlineTemplateScroll = impressOutlinePanel.findViewById(R.id.impress_outline_template_scroll);
        View templateGrid = impressOutlinePanel.findViewById(R.id.template_grid_container);
        if (templateGrid instanceof LinearLayout) {
            impressTemplateGridContainer = (LinearLayout) templateGrid;
        }

        View closeBtn = impressOutlinePanel.findViewById(R.id.impress_outline_close_button);
        closeBtn.setOnClickListener(v -> dismissImpressOutlineDialog());
        if (impressOutlineBackBtn != null) {
            impressOutlineBackBtn.setOnClickListener(v -> onImpressOutlineBack());
        }

        impressOutlineModeCard.setOnClickListener(v -> showImpressOutlineModePicker());
        impressOutlinePagePill.setOnClickListener(v -> showImpressOutlineOptionPicker(
                R.array.impress_outline_page_options, impressOutlinePageIndex,
                idx -> {
                    impressOutlinePageIndex = idx;
                    impressOutlinePagePill.setText(getImpressOutlineOptionLabel(
                            R.array.impress_outline_page_options, idx));
                }));
        impressOutlineAudiencePill.setOnClickListener(v -> showImpressOutlineOptionPicker(
                R.array.impress_outline_audience_options, impressOutlineAudienceIndex,
                idx -> {
                    impressOutlineAudienceIndex = idx;
                    impressOutlineAudiencePill.setText(getImpressOutlineOptionLabel(
                            R.array.impress_outline_audience_options, idx));
                }));
        impressOutlineStylePill.setOnClickListener(v -> showImpressOutlineOptionPicker(
                R.array.impress_outline_style_options, impressOutlineStyleIndex,
                idx -> {
                    impressOutlineStyleIndex = idx;
                    impressOutlineStylePill.setText(getImpressOutlineOptionLabel(
                            R.array.impress_outline_style_options, idx));
                }));

        if (impressOutlineDocUploadZone != null) {
            impressOutlineDocUploadZone.setOnClickListener(v -> pickImpressOutlineDocument());
        }
        View impressOutlineDocReselectBtn = impressOutlinePanel.findViewById(R.id.impress_outline_doc_reselect_btn);
        if (impressOutlineDocReselectBtn != null) {
            impressOutlineDocReselectBtn.setOnClickListener(v -> pickImpressOutlineDocument());
        }

        impressOutlineGenerateBtn.setOnClickListener(v -> onImpressOutlineGenerate());
        if (impressOutlineStopGroup != null) {
            impressOutlineStopGroup.setOnClickListener(v -> onImpressOutlineStop());
        }
        impressOutlineRegenerateBtn.setOnClickListener(v -> onImpressOutlineGenerate());
        impressOutlineErrorRetryBtn.setOnClickListener(v -> onImpressOutlineGenerate());
        impressOutlineTemplateBtn.setOnClickListener(v -> openImpressTemplateSelectSheet());
        if (impressOutlineCopyRow != null) {
            impressOutlineCopyRow.setOnClickListener(v -> copyImpressOutlineToClipboard());
        }
        if (impressOutlineTemplateGenerateBtn != null) {
            impressOutlineTemplateGenerateBtn.setOnClickListener(v -> onTemplateSelected());
        }
        if (impressTemplateStyleFilter != null) {
            impressTemplateStyleFilter.setOnClickListener(v -> showImpressTemplateStyleFilterPicker());
        }

        loadImpressTemplateIndex();
        refreshImpressOutlinePillLabels();
        applyImpressOutlineEditorTheme(impressOutlinePanel);
    }

    private void refreshImpressOutlinePillLabels() {
        if (impressOutlinePagePill != null) {
            impressOutlinePagePill.setText(getImpressOutlineOptionLabel(
                    R.array.impress_outline_page_options, impressOutlinePageIndex));
        }
        if (impressOutlineAudiencePill != null) {
            impressOutlineAudiencePill.setText(getImpressOutlineOptionLabel(
                    R.array.impress_outline_audience_options, impressOutlineAudienceIndex));
        }
        if (impressOutlineStylePill != null) {
            impressOutlineStylePill.setText(getImpressOutlineOptionLabel(
                    R.array.impress_outline_style_options, impressOutlineStyleIndex));
        }
    }

    private String getImpressOutlineOptionLabel(int arrayResId, int index) {
        String[] items = activity.getResources().getStringArray(arrayResId);
        if (index < 0 || index >= items.length) {
            return items.length > 0 ? items[0] : "";
        }
        return items[index];
    }

    private interface ImpressOutlineOptionCallback {
        void onSelected(int index);
    }

    private void showImpressOutlineOptionPicker(int arrayResId, int selectedIndex,
            ImpressOutlineOptionCallback callback) {
        String[] items = activity.getResources().getStringArray(arrayResId);
        View anchor;
        if (arrayResId == R.array.impress_outline_page_options) {
            anchor = impressOutlinePagePill;
        } else if (arrayResId == R.array.impress_outline_audience_options) {
            anchor = impressOutlineAudiencePill;
        } else {
            anchor = impressOutlineStylePill;
        }
        showImpressAnchorPicker(anchor, items, selectedIndex, callback);
    }

    private void showImpressOutlineModePicker() {
        int selected = 0;
        for (int i = 0; i < IMPRESS_OUTLINE_MODE_TYPES.length; i++) {
            if (IMPRESS_OUTLINE_MODE_TYPES[i].equals(impressOutlineInputType)) {
                selected = i;
                break;
            }
        }
        dismissImpressOptionPopup();
        View arrow = impressOutlinePanel.findViewById(R.id.impress_outline_mode_arrow);
        arrow.setRotation(180);
        WaiDropdownPopup.show(activity, impressOutlineModeCard, impressOutlinePanel,
                IMPRESS_OUTLINE_MODE_LABELS, selected,
                Math.round(impressOutlineModeCard.getWidth() / activity.getResources().getDisplayMetrics().density),
                WaiDropdownPopup.Style.GRADIENT, null,
                (idx, label) -> switchImpressOutlineInputType(IMPRESS_OUTLINE_MODE_TYPES[idx]),
                () -> arrow.setRotation(0));
    }

    private static final int IMPRESS_TEXT_HIGHLIGHT = Color.argb(0x33, 0xEC, 0x5D, 0x1F);

    private void applyImpressOutlineEditorTheme(View view) {
        if (view instanceof EditText) {
            EditText editText = (EditText) view;
            editText.setHighlightColor(IMPRESS_TEXT_HIGHLIGHT);
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
                editText.setTextCursorDrawable(R.drawable.lolib_impress_text_cursor);
            }
        } else if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                applyImpressOutlineEditorTheme(group.getChildAt(i));
            }
        }
    }

    private void showImpressTemplateStyleFilterPicker() {
        String[] items = activity.getResources().getStringArray(R.array.impress_template_style_filter_options);
        showImpressAnchorPicker(impressTemplateStyleFilter, items, impressTemplateStyleFilterIndex,
                idx -> {
                    impressTemplateStyleFilterIndex = idx;
                    if (impressTemplateStyleFilter != null) {
                        impressTemplateStyleFilter.setText(items[idx]);
                    }
                    populateImpressTemplateGrid();
                });
    }

    private int getImpressOutlineTypeIndex(String typeKey) {
        for (int i = 0; i < IMPRESS_OUTLINE_TYPE_KEYS.length; i++) {
            if (IMPRESS_OUTLINE_TYPE_KEYS[i].equals(typeKey)) {
                return i;
            }
        }
        return 3;
    }

    private String getImpressOutlineTypeLabel(String typeKey) {
        int index = getImpressOutlineTypeIndex(typeKey);
        String[] items = activity.getResources().getStringArray(R.array.impress_outline_type_options);
        if (index >= 0 && index < items.length) {
            return items[index];
        }
        return items[3];
    }

    private void showImpressAnchorPicker(View anchor, String[] items, int selectedIndex,
            ImpressOutlineOptionCallback callback) {
        if (anchor == null || items == null || items.length == 0) {
            return;
        }
        Runnable showPopup = () -> {
            dismissImpressOptionPopup();

            View content = activity.getLayoutInflater().inflate(R.layout.lolib_popup_impress_option_list, null);
            LinearLayout list = content.findViewById(R.id.impress_option_list);
            for (int i = 0; i < items.length; i++) {
                View row = activity.getLayoutInflater().inflate(R.layout.lolib_item_impress_option_row, list, false);
                TextView label = row.findViewById(R.id.impress_option_item_label);
                ImageView check = row.findViewById(R.id.impress_option_item_check);
                label.setText(items[i]);
                boolean selected = i == selectedIndex;
                check.setVisibility(selected ? View.VISIBLE : View.GONE);
                final int idx = i;
                row.setOnClickListener(v -> {
                    callback.onSelected(idx);
                    dismissImpressOptionPopup();
                });
                list.addView(row);
            }

            int popupWidth = Math.max(anchor.getWidth(), dpToPx(120));
            int rowHeight = dpToPx(44);
            int verticalPadding = dpToPx(12);
            int contentHeight = items.length * rowHeight + verticalPadding;
            int maxPopupHeight = rowHeight * 5 + verticalPadding;
            int popupHeight = Math.min(contentHeight, maxPopupHeight);

            impressOptionPopup = new PopupWindow(content, popupWidth, popupHeight, true);
            impressOptionPopup.setOutsideTouchable(true);
            impressOptionPopup.setFocusable(true);
            impressOptionPopup.setElevation(dpToPx(8));
            impressOptionPopup.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            impressOptionPopup.setOnDismissListener(() -> impressOptionPopup = null);

            int[] anchorLoc = new int[2];
            anchor.getLocationOnScreen(anchorLoc);
            android.graphics.Rect frame = new android.graphics.Rect();
            anchor.getWindowVisibleDisplayFrame(frame);
            int gap = dpToPx(4);
            int below = anchorLoc[1] + anchor.getHeight() + gap;
            int above = anchorLoc[1] - gap;
            int availableBelow = frame.bottom - below;
            int availableAbove = above - frame.top;
            boolean openUp = availableBelow < popupHeight && availableAbove > availableBelow;
            int height = Math.max(1, Math.min(popupHeight, openUp ? availableAbove : availableBelow));
            impressOptionPopup.setHeight(height);
            int x = Math.max(frame.left, Math.min(anchorLoc[0], frame.right - popupWidth));
            int[] window = new int[2];
            anchor.getLocationInWindow(window);
            impressOptionPopup.showAtLocation(anchor, Gravity.TOP | Gravity.LEFT,
                    x - anchorLoc[0] + window[0], (openUp ? above - height : below) - anchorLoc[1] + window[1]);
        };
        if (anchor.getWidth() > 0) {
            showPopup.run();
        } else {
            anchor.post(showPopup);
        }
    }

    void dismissImpressOptionPopup() {
        WaiDropdownPopup.dismissIfShowing();
        if (impressOptionPopup != null) {
            if (impressOptionPopup.isShowing()) {
                impressOptionPopup.dismiss();
            }
            impressOptionPopup = null;
        }
    }

    private void bindImpressOutlineRow(View card, JSONObject slide, int index, int totalCount,
            int firstContentRowIndex) {
        TextView pageLabel = card.findViewById(R.id.impress_outline_card_page_label);
        EditText titleInput = card.findViewById(R.id.impress_outline_card_title);
        EditText contentInput = card.findViewById(R.id.impress_outline_card_content);
        TextView typeTag = card.findViewById(R.id.impress_outline_card_type_tag);
        ImageView expandBtn = card.findViewById(R.id.impress_outline_card_expand);

        String type = slide.optString("type", "section");
        pageLabel.setText("P" + slide.optInt("page", index + 1));
        typeTag.setText(getImpressOutlineTypeLabel(type));
        typeTag.setTag(type);
        titleInput.setText(slide.optString("title", ""));
        applyImpressOutlineEditorTheme(titleInput);

        String content = slide.optString("content", "");
        if (contentInput != null) {
            if (content.isEmpty()) {
                contentInput.setVisibility(View.GONE);
                if (expandBtn != null) {
                    expandBtn.setVisibility(View.GONE);
                }
            } else {
                contentInput.setText(content);
                applyImpressOutlineEditorTheme(contentInput);
                boolean defaultExpanded = index == firstContentRowIndex;
                contentInput.setVisibility(defaultExpanded ? View.VISIBLE : View.GONE);
                if (expandBtn != null) {
                    expandBtn.setVisibility(View.VISIBLE);
                    expandBtn.setImageResource(defaultExpanded
                            ? R.drawable.lolib_ic_chevron_down
                            : R.drawable.lolib_ic_chevron_right);
                    expandBtn.setOnClickListener(v -> toggleImpressOutlineRowExpand(card));
                }
            }
        }

        if (index < totalCount - 1) {
            View divider = new View(activity);
            divider.setLayoutParams(new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, 1));
            divider.setBackgroundColor(0xFFF0F0F0);
            impressOutlineCardContainer.addView(card);
            impressOutlineCardContainer.addView(divider);
        } else {
            impressOutlineCardContainer.addView(card);
        }
    }

    private void toggleImpressOutlineRowExpand(View card) {
        EditText contentInput = card.findViewById(R.id.impress_outline_card_content);
        ImageView expandBtn = card.findViewById(R.id.impress_outline_card_expand);
        if (contentInput == null || expandBtn == null) {
            return;
        }
        boolean expanded = contentInput.getVisibility() == View.VISIBLE;
        contentInput.setVisibility(expanded ? View.GONE : View.VISIBLE);
        expandBtn.setImageResource(expanded
                ? R.drawable.lolib_ic_chevron_right
                : R.drawable.lolib_ic_chevron_down);
    }

    private void updateTemplateGenerateButtonState() {
        if (impressOutlineTemplateGenerateBtn == null) {
            return;
        }
        boolean enabled = selectedTemplateId != null && !selectedTemplateId.isEmpty();
        impressOutlineTemplateGenerateBtn.setEnabled(enabled);
        impressOutlineTemplateGenerateBtn.setAlpha(enabled ? 1f : 0.45f);
    }

    private void onImpressOutlineBack() {
        if (impressOutlineTemplateGroup != null
                && impressOutlineTemplateGroup.getVisibility() == View.VISIBLE) {
            setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_COMPLETED);
            return;
        }
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_INPUT);
    }

    private void copyImpressOutlineToClipboard() {
        if (impressOutlineCardContainer == null) {
            return;
        }
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < impressOutlineCardContainer.getChildCount(); i++) {
            View row = impressOutlineCardContainer.getChildAt(i);
            if (row == null) {
                continue;
            }
            TextView pageLabel = row.findViewById(R.id.impress_outline_card_page_label);
            EditText titleInput = row.findViewById(R.id.impress_outline_card_title);
            EditText contentInput = row.findViewById(R.id.impress_outline_card_content);
            if (titleInput == null) {
                continue;
            }
            if (pageLabel != null && pageLabel.getText() != null) {
                sb.append(pageLabel.getText()).append(' ');
            }
            if (titleInput.getText() != null) {
                sb.append(titleInput.getText()).append('\n');
            }
            if (contentInput != null && contentInput.getVisibility() == View.VISIBLE
                    && contentInput.getText() != null && contentInput.getText().length() > 0) {
                sb.append(contentInput.getText()).append('\n');
            }
            sb.append('\n');
        }
        android.content.ClipboardManager clipboard =
                (android.content.ClipboardManager) activity.getSystemService(android.content.Context.CLIPBOARD_SERVICE);
        if (clipboard != null) {
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText("outline", sb.toString().trim()));
            Toast.makeText(activity, "大纲已复制", Toast.LENGTH_SHORT).show();
        }
    }

    void setImpressOutlineDialogState(int state) {
        impressOutlineDialogState = state;
        impressOutlineInputGroup.setVisibility(state == IMPRESS_OUTLINE_STATE_INPUT ? View.VISIBLE : View.GONE);
        if (impressOutlineGeneratingGroup != null) {
            impressOutlineGeneratingGroup.setVisibility(
                    state == IMPRESS_OUTLINE_STATE_GENERATING ? View.VISIBLE : View.GONE);
        }
        boolean generating = state == IMPRESS_OUTLINE_STATE_GENERATING;
        int gutter = AiDialogHelper.applyOverlayShadow(impressOutlinePanel);
        impressOutlinePanel.setPadding(impressOutlinePanel.getPaddingLeft(), gutter + dpToPx(generating ? 6 : 20),
                impressOutlinePanel.getPaddingRight(), gutter + dpToPx(generating ? 18 : 24));
        impressOutlineGeneratingSpinner.clearAnimation();
        if (generating) {
            previewBuffer.setLength(0);
            TextView previous = impressOutlinePanel.findViewById(R.id.impress_outline_generating_previous);
            TextView latest = impressOutlinePanel.findViewById(R.id.impress_outline_generating_latest);
            previous.setText("");
            latest.setText("");
            impressOutlineGeneratingQuery.setText("document".equals(impressOutlineInputType)
                    ? impressOutlineDocDisplayName : impressOutlineLastInput);
            android.view.animation.RotateAnimation spin = new android.view.animation.RotateAnimation(
                    0, 360, android.view.animation.Animation.RELATIVE_TO_SELF, .5f,
                    android.view.animation.Animation.RELATIVE_TO_SELF, .5f);
            spin.setDuration(900);
            spin.setRepeatCount(android.view.animation.Animation.INFINITE);
            spin.setInterpolator(new android.view.animation.LinearInterpolator());
            impressOutlineGeneratingSpinner.startAnimation(spin);
            TextView status = impressOutlineGeneratingStatus;
            status.post(() -> {
                if (impressOutlineDialogState != IMPRESS_OUTLINE_STATE_GENERATING) return;
                status.getPaint().setShader(new android.graphics.LinearGradient(0, 0,
                        status.getPaint().measureText(status.getText().toString()), status.getTextSize(),
                        0xffdd00ce, 0xff1da8ff, android.graphics.Shader.TileMode.CLAMP));
                status.invalidate();
            });
        }
        impressOutlineCompletedGroup.setVisibility(state == IMPRESS_OUTLINE_STATE_COMPLETED ? View.VISIBLE : View.GONE);
        impressOutlineErrorGroup.setVisibility(state == IMPRESS_OUTLINE_STATE_ERROR ? View.VISIBLE : View.GONE);
        impressOutlineGeneratingPptGroup.setVisibility(
                state == IMPRESS_OUTLINE_STATE_GENERATING_PPT ? View.VISIBLE : View.GONE);
        if (impressOutlineTemplateGroup != null) {
            impressOutlineTemplateGroup.setVisibility(
                    state == IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT ? View.VISIBLE : View.GONE);
        }
        if (impressOutlineTitle != null) {
            if (state == IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT) {
                impressOutlineTitle.setText(R.string.impress_template_select_title);
            } else if (state == IMPRESS_OUTLINE_STATE_GENERATING_PPT) {
                impressOutlineTitle.setText(R.string.impress_generating_ppt);
            } else if (state == IMPRESS_OUTLINE_STATE_COMPLETED) {
                impressOutlineTitle.setText(R.string.impress_ppt_outline_title);
            } else {
                impressOutlineTitle.setText(R.string.impress_ppt_dialog_title);
            }
        }
        if (impressOutlineBackBtn != null) {
            boolean showBack = state == IMPRESS_OUTLINE_STATE_COMPLETED
                    || state == IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT;
            impressOutlineBackBtn.setVisibility(showBack ? View.VISIBLE : View.GONE);
        }
        if (state != IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT
                && state != IMPRESS_OUTLINE_STATE_GENERATING_PPT) {
            selectedTemplateId = "";
            selectedTemplateCardView = null;
        }
        updateImpressOutlineScrollMaxHeights();
        if (impressOutlinePanel != null) {
            impressOutlinePanel.post(this::positionImpressOutlineDialogCenter);
        }
    }

    private void updateImpressOutlineScrollMaxHeights() {
        // 完成态 / 模板态 ScrollView 已用 layout_weight 填满标题与底栏之间的空间，无需再设固定高度。
    }

    void positionImpressOutlineDialogCenter() {
        if (impressOutlinePanel == null) return;
        View parent = (View) impressOutlinePanel.getParent();
        if (!(parent instanceof ConstraintLayout)) return;
        int parentWidth = parent.getWidth();
        int parentHeight = parent.getHeight();
        if (parentWidth <= 0 || parentHeight <= 0) return;
        int shadowGutter = AiDialogHelper.applyOverlayShadow(impressOutlinePanel);
        int targetWidth = Math.min(dpToPx(335), parentWidth - 2 * shadowGutter) + 2 * shadowGutter;
        int targetHeight;
        switch (impressOutlineDialogState) {
            case IMPRESS_OUTLINE_STATE_COMPLETED:
            case IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT:
                targetHeight = (int) (parentHeight * 0.70f);
                break;
            case IMPRESS_OUTLINE_STATE_GENERATING_PPT:
                targetHeight = dpToPx(280);
                break;
            case IMPRESS_OUTLINE_STATE_INPUT:
                // The scrollable form has a fixed footer. Measure it with a bounded viewport.
                targetHeight = dpToPx(540);
                break;
            case IMPRESS_OUTLINE_STATE_ERROR:
                targetHeight = dpToPx(240);
                break;
            case IMPRESS_OUTLINE_STATE_GENERATING:
                targetHeight = dpToPx(379) + 2 * shadowGutter;
                break;
            default:
                targetHeight = ViewGroup.LayoutParams.WRAP_CONTENT;
                break;
        }

        ConstraintLayout.LayoutParams lp =
                (ConstraintLayout.LayoutParams) impressOutlinePanel.getLayoutParams();
        if (targetHeight == ViewGroup.LayoutParams.WRAP_CONTENT) {
            impressOutlinePanel.measure(
                    View.MeasureSpec.makeMeasureSpec(targetWidth, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
            targetHeight = Math.min(
                    impressOutlinePanel.getMeasuredHeight(),
                    AiDialogHelper.computeMaxHeightHugPx(activity.getResources()));
        }
        int availableHeight = parentHeight - dpToPx(16);
        View topToolbar = activity.findViewById(R.id.doc_top_toolbar_include);
        View bottomToolbar = activity.findViewById(R.id.doc_bottom_toolbar);
        if (topToolbar != null && topToolbar.isShown()) availableHeight -= topToolbar.getHeight();
        if (bottomToolbar != null && bottomToolbar.isShown()) availableHeight -= bottomToolbar.getHeight();
        targetHeight = Math.min(targetHeight, Math.max(dpToPx(140), availableHeight));
        if (hostDialog == null) {
            AiDialogHelper.applyOverlayCenterConstraintsInChromeArea(lp, targetWidth, targetHeight,
                    R.id.doc_top_toolbar_include, R.id.doc_bottom_toolbar);
        } else {
            lp.width = targetWidth;
            lp.height = targetHeight;
            lp.startToStart = lp.endToEnd = lp.topToTop = lp.bottomToBottom = ConstraintLayout.LayoutParams.PARENT_ID;
        }
        if (impressOutlineDialogState == IMPRESS_OUTLINE_STATE_GENERATING) {
            int height = targetHeight - 2 * shadowGutter;
            boolean compact = height < dpToPx(335);
            ((ViewGroup.MarginLayoutParams) impressOutlineStopGroup.getLayoutParams()).topMargin =
                    dpToPx(compact ? 8 : 34);
            impressOutlinePanel.findViewById(R.id.impress_outline_preview)
                    .setVisibility(height < dpToPx(240) ? View.GONE : View.VISIBLE);
            impressOutlinePanel.findViewById(R.id.impress_outline_generating_previous)
                    .setVisibility(compact ? View.GONE : View.VISIBLE);
            impressOutlinePanel.findViewById(R.id.impress_outline_generating_latest)
                    .setVisibility(compact ? View.GONE : View.VISIBLE);
        }
        impressOutlinePanel.setLayoutParams(lp);
        updateImpressOutlineScrollMaxHeights();
    }

    private void switchImpressOutlineInputType(String type) {
        impressOutlineInputType = type;
        if (impressOutlineModeLabel != null) {
            for (int i = 0; i < IMPRESS_OUTLINE_MODE_TYPES.length; i++) {
                if (IMPRESS_OUTLINE_MODE_TYPES[i].equals(type)) {
                    impressOutlineModeLabel.setText(IMPRESS_OUTLINE_MODE_LABELS[i]);
                    break;
                }
            }
        }

        impressOutlineQuickInput.setVisibility(View.GONE);
        impressOutlineDocGroup.setVisibility(View.GONE);
        impressOutlinePasteInput.setVisibility(View.GONE);

        switch (type) {
            case "quick":
                impressOutlineQuickInput.setVisibility(View.VISIBLE);
                break;
            case "document":
                impressOutlineDocGroup.setVisibility(View.VISIBLE);
                updateImpressOutlineDocUi();
                break;
            case "outline":
                impressOutlinePasteInput.setVisibility(View.VISIBLE);
                break;
            default:
                impressOutlineQuickInput.setVisibility(View.VISIBLE);
                break;
        }
    }

    void openImpressOutlineDialog() {
        impressCreationTitle = "";
        impressOutlineInputType = "quick";
        impressOutlineDocFileContent = "";
        impressOutlineDocDisplayName = "";
        updateImpressOutlineDocUi();
        switchImpressOutlineInputType("quick");
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_INPUT);
        if (hostDialog == null) impressOutlineOverlay.setVisibility(View.VISIBLE);
        impressOutlinePanel.setVisibility(View.VISIBLE);
        impressOutlinePanel.post(this::positionImpressOutlineDialogCenter);
        Log.i(TAG, "impress_outline_open");
    }

    public void dismissImpressOutlineDialog() {
        if (impressOutlineGeneratingSpinner != null) impressOutlineGeneratingSpinner.clearAnimation();
        impressCreationTitle = "";
        if (!impressOutlineActiveRequestId.isEmpty()) {
            cancelAiRequest(impressOutlineActiveRequestId);
            impressOutlineActiveRequestId = "";
        }
        if (!generateActiveRequestId.isEmpty()) {
            cancelAiRequest(generateActiveRequestId);
            generateActiveRequestId = "";
        }
        generateAccumulatedByOutlineIndex.clear();
        pptGenerationTemplateId = "";
        dismissImpressOptionPopup();
        ++generation;
        if (hostDialog != null) {
            if (hostDialog.isShowing()) hostDialog.dismiss();
        } else if (impressOutlineOverlay != null) {
            impressOutlineOverlay.setVisibility(View.GONE);
        }
        if (impressOutlinePanel != null) impressOutlinePanel.setVisibility(View.GONE);
        Log.i(TAG, "impress_outline_dismiss");
    }

    private void onImpressOutlineGenerate() {
        String userInput = "";
        if ("quick".equals(impressOutlineInputType)) {
            userInput = impressOutlineQuickInput.getText().toString().trim();
        } else if ("document".equals(impressOutlineInputType)) {
            userInput = impressOutlineDocFileContent;
        } else {
            userInput = impressOutlinePasteInput.getText().toString().trim();
        }

        if (userInput.isEmpty()) {
            Toast.makeText(activity,
                    "document".equals(impressOutlineInputType) ? "请先选择文件" : "请输入内容",
                    Toast.LENGTH_SHORT).show();
            return;
        }
        hideKeyboard();
        impressOutlineLastInput = userInput;
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_GENERATING);
        startImpressOutlineRequest(userInput);
    }

    private void onImpressOutlineStop() {
        String rid = impressOutlineActiveRequestId;
        if (!rid.isEmpty()) {
            cancelAiRequest(rid);
            impressOutlineRequestIds.add(rid);
            impressOutlineActiveRequestId = "";
        }
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_INPUT);
        Log.i(TAG, "impress_outline_stopped requestId=" + rid);
    }

    private void startImpressOutlineRequest(String userInput) {
        if (!modelReady()) {
            setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_INPUT);
            return;
        }
        String requestId = "impress-outline-" + java.util.UUID.randomUUID().toString();
        impressOutlineActiveRequestId = requestId;
        impressOutlineRequestIds.add(requestId);

        String pageItem = getImpressOutlineOptionLabel(
                R.array.impress_outline_page_options, impressOutlinePageIndex);
        int pageRange = 10;
        if (pageItem != null) {
            if (pageItem.startsWith("11")) {
                pageRange = 20;
            } else if (pageItem.startsWith("21")) {
                pageRange = 30;
            } else if (pageItem.contains("30+")) {
                pageRange = 40;
            }
        }
        String audience = getImpressOutlineOptionLabel(
                R.array.impress_outline_audience_options, impressOutlineAudienceIndex);
        String style = getImpressOutlineOptionLabel(
                R.array.impress_outline_style_options, impressOutlineStyleIndex);

        try {
            JSONObject request = new JSONObject();
            request.put("requestId", requestId);
            request.put("taskType", AiChatCoordinator.MODE_IMPRESS_OUTLINE);
            request.put("inputType", impressOutlineInputType);
            request.put("userInput", userInput);
            request.put("pageRange", pageRange);
            request.put("audience", audience);
            request.put("style", style);
            sendRequest(request);
        } catch (JSONException e) {
            setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_INPUT);
            Toast.makeText(activity, "请求构建失败", Toast.LENGTH_SHORT).show();
        }
    }

    public void onImpressOutlineDone(String requestId, String text) {
        if (!requestId.equals(impressOutlineActiveRequestId)) return;
        if (text == null || text.isEmpty()) {
            activity.runOnUiThread(() -> {
                impressOutlineErrorText.setText("AI 返回为空，请重试");
                setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_ERROR);
            });
            return;
        }
        activity.runOnUiThread(() -> parseAndShowImpressOutline(text));
    }

    private void parseAndShowImpressOutline(String jsonText) {
        try {
            JSONObject result = parseImpressOutlineObject(jsonText);
            JSONArray slides = result.optJSONArray("slides");
            if (slides == null || slides.length() == 0) {
                throw new JSONException("slides array is empty");
            }

            // Save slides JSON for template generation
            impressOutlineSlidesJson = slides;
            impressOutlineCardContainer.removeAllViews();
            int firstContentRowIndex = -1;
            for (int i = 0; i < slides.length(); i++) {
                JSONObject slide = slides.getJSONObject(i);
                if (firstContentRowIndex < 0
                        && slide.optString("content", "").length() > 0) {
                    firstContentRowIndex = i;
                }
            }
            for (int i = 0; i < slides.length(); i++) {
                JSONObject slide = slides.getJSONObject(i);
                View card = activity.getLayoutInflater().inflate(
                        R.layout.lolib_item_impress_outline_row, impressOutlineCardContainer, false);
                bindImpressOutlineRow(card, slide, i, slides.length(), firstContentRowIndex);
            }
            setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_COMPLETED);
        } catch (JSONException e) {
            String reason = outlineParseReason(e);
            Log.w(TAG, "impress_outline_parse_fail reason=" + reason);
            impressOutlineErrorText.setText("大纲解析失败：" + reason);
            setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_ERROR);
        }
    }

    private JSONObject parseImpressOutlineObject(String raw) throws JSONException {
        String text = raw == null ? "" : raw.trim();
        if (text.startsWith("```")) {
            int newline = text.indexOf('\n');
            text = (newline >= 0 ? text.substring(newline + 1) : text.substring(3)).trim();
            if (text.endsWith("```")) {
                text = text.substring(0, text.length() - 3).trim();
            }
        }
        int start = text.indexOf('{');
        int end = text.lastIndexOf('}');
        if (start >= 0 && end > start) {
            text = text.substring(start, end + 1);
        }
        String repaired = repairImpressOutlineJson(text);
        JSONException last = null;
        for (String candidate : new String[] {text, repaired}) {
            if (candidate == null || candidate.isEmpty()) continue;
            try {
                JSONObject obj = new JSONObject(candidate);
                JSONArray slides = obj.optJSONArray("slides");
                if (slides != null && slides.length() > 0) return obj;
                last = new JSONException("slides array is empty");
            } catch (JSONException e) {
                last = e;
            }
        }
        JSONObject recovered = recoverImpressOutlineSlides(repaired);
        if (recovered != null) {
            Log.i(TAG, "impress_outline_parse_recovered slides="
                    + recovered.getJSONArray("slides").length() + " len=" + text.length());
            return recovered;
        }
        String reason = outlineParseReason(last);
        Log.w(TAG, "impress_outline_parse_fail len=" + text.length() + " reason=" + reason);
        throw new JSONException(reason);
    }

    /** org.json 的 message 会带上整段原文，界面只保留原因。 */
    private static String outlineParseReason(JSONException error) {
        String message = error == null || error.getMessage() == null
                ? "outline json invalid" : error.getMessage();
        int of = message.indexOf(" of ");
        if (of > 0) message = message.substring(0, of);
        if (message.length() > 80) message = message.substring(0, 80);
        return message;
    }

    /**
     * 后面的页损坏时，从最后一个完整页往前试，保留前面已经合法的页。
     * 证据：2026-10-15 18:06 的返回在第 2 页写成 "title":目录"，整段被拒绝。
     */
    private static JSONObject recoverImpressOutlineSlides(String text) {
        if (text == null || text.isEmpty()) return null;
        boolean inString = false;
        boolean escape = false;
        int depth = 0;
        java.util.List<Integer> slideEnds = new java.util.ArrayList<>();
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (inString) {
                if (escape) {
                    escape = false;
                    continue;
                }
                if (c == '\\') {
                    escape = true;
                    continue;
                }
                if (c == '"') inString = false;
                continue;
            }
            if (c == '"') {
                inString = true;
                continue;
            }
            if (c == '{' || c == '[') {
                depth++;
            } else if (c == '}' || c == ']') {
                depth--;
                if (c == '}' && depth == 2) slideEnds.add(i);
            }
        }
        for (int i = slideEnds.size() - 1; i >= 0; i--) {
            String candidate = text.substring(0, slideEnds.get(i) + 1) + "]}";
            try {
                JSONObject obj = new JSONObject(candidate);
                JSONArray slides = obj.optJSONArray("slides");
                if (slides != null && slides.length() > 0) return obj;
            } catch (JSONException ignored) {
            }
        }
        return null;
    }

    /** 模型常在字符串里输出真实换行，或在 } ] 前留逗号。org.json 会因此整段拒绝。 */
    private static String repairImpressOutlineJson(String text) {
        if (text == null || text.isEmpty()) return "";
        StringBuilder out = new StringBuilder(text.length() + 16);
        boolean inString = false;
        boolean escape = false;
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (inString) {
                if (escape) {
                    out.append(c);
                    escape = false;
                    continue;
                }
                if (c == '\\') {
                    out.append(c);
                    escape = true;
                    continue;
                }
                if (c == '"') {
                    inString = false;
                    out.append(c);
                    continue;
                }
                if (c == '\n') {
                    out.append("\\n");
                    continue;
                }
                if (c == '\r') continue;
                if (c == '\t') {
                    out.append("\\t");
                    continue;
                }
                out.append(c);
                continue;
            }
            if (c == '"') {
                inString = true;
                out.append(c);
                continue;
            }
            if (c == ',') {
                int j = i + 1;
                while (j < text.length() && Character.isWhitespace(text.charAt(j))) j++;
                if (j < text.length() && (text.charAt(j) == '}' || text.charAt(j) == ']')) {
                    continue;
                }
            }
            out.append(c);
        }
        return out.toString();
    }

    private void updateImpressOutlineDocUi() {
        boolean hasFile = impressOutlineDocFileContent != null
                && !impressOutlineDocFileContent.isEmpty();
        if (impressOutlineDocEmptyState != null) {
            impressOutlineDocEmptyState.setVisibility(hasFile ? View.GONE : View.VISIBLE);
        }
        if (impressOutlineDocSelectedState != null) {
            impressOutlineDocSelectedState.setVisibility(hasFile ? View.VISIBLE : View.GONE);
        }
        if (hasFile && impressOutlineDocFileName != null) {
            String name = impressOutlineDocDisplayName;
            if (name == null || name.isEmpty()) {
                name = "未知文件";
            }
            impressOutlineDocFileName.setText(name);
        }
    }

    private void pickImpressOutlineDocument() {
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        String[] mimeTypes = {
                "text/plain",
                "application/pdf",
                "application/msword",
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                "application/vnd.oasis.opendocument.text",
                "application/vnd.oasis.opendocument.spreadsheet",
                "application/vnd.oasis.opendocument.presentation"
        };
        intent.putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes);
        activity.startActivityForResult(intent, REQUEST_CODE_IMPRESS_PICK_DOC);
    }

    public void handleImpressOutlineDocPicked(Uri uri) {
        String mimeType = activity.getContentResolver().getType(uri);
        impressOutlineDocDisplayName = resolveImpressOutlineDocDisplayName(uri);
        String ext = impressOutlineDocExtension(uri);
        if (mimeType != null) {
            mimeType = mimeType.toLowerCase(Locale.US);
        }

        try {
            if ("text/plain".equals(mimeType) || ".txt".equals(ext)) {
                try (InputStream is = activity.getContentResolver().openInputStream(uri);
                     BufferedReader reader = new BufferedReader(new InputStreamReader(is, StandardCharsets.UTF_8))) {
                    StringBuilder sb = new StringBuilder();
                    String line;
                    int totalChars = 0;
                    while ((line = reader.readLine()) != null && totalChars < 150000) {
                        sb.append(line).append("\n");
                        totalChars += line.length() + 1;
                    }
                    setImpressOutlineDocLoaded(sb.toString());
                }
            } else if (isImpressOutlineDocx(mimeType, ext)) {
                extractDocxTextFromUri(uri);
            } else if (isImpressOutlineOdf(mimeType, ext)) {
                extractOdfTextFromUri(uri);
            } else if ("application/pdf".equals(mimeType) || ".pdf".equals(ext)) {
                extractPdfText(uri);
            } else if ("application/msword".equals(mimeType) || ".doc".equals(ext)) {
                setImpressOutlineDocLoadFailed("暂不支持旧版 .doc，请转存为 .docx");
            } else {
                setImpressOutlineDocLoadFailed("不支持的文件类型，请使用DOC、PDF或TXT");
            }
        } catch (Exception e) {
            Log.e(TAG, "impress_outline_doc_read_error", e);
            setImpressOutlineDocLoadFailed("文件读取失败：" + e.getMessage());
        }
    }

    private boolean isImpressOutlineDocx(String mimeType, String ext) {
        if (".docx".equals(ext)) {
            return true;
        }
        return "application/vnd.openxmlformats-officedocument.wordprocessingml.document".equals(mimeType);
    }

    private boolean isImpressOutlineOdf(String mimeType, String ext) {
        return ".odt".equals(ext) || ".ods".equals(ext) || ".odp".equals(ext)
                || "application/vnd.oasis.opendocument.text".equals(mimeType)
                || "application/vnd.oasis.opendocument.spreadsheet".equals(mimeType)
                || "application/vnd.oasis.opendocument.presentation".equals(mimeType);
    }

    private String impressOutlineDocExtension(Uri uri) {
        String fileName = uri.getLastPathSegment();
        if (fileName == null) {
            return "";
        }
        int dot = fileName.lastIndexOf('.');
        if (dot < 0 || dot == fileName.length() - 1) {
            return "";
        }
        return fileName.substring(dot).toLowerCase(Locale.US);
    }

    private long impressOutlineOpenableSize(Uri uri) {
        try (android.database.Cursor c = activity.getContentResolver().query(
                uri, new String[]{android.provider.OpenableColumns.SIZE}, null, null, null)) {
            if (c != null && c.moveToFirst()) {
                int idx = c.getColumnIndex(android.provider.OpenableColumns.SIZE);
                if (idx >= 0 && !c.isNull(idx)) {
                    return c.getLong(idx);
                }
            }
        } catch (Exception ignored) {
        }
        return -1;
    }

    /** content:// 的 lastPathSegment 常是文档 ID（如 1342）而非文件名，须查 DISPLAY_NAME。 */
    private String resolveImpressOutlineDocDisplayName(Uri uri) {
        try (android.database.Cursor c = activity.getContentResolver().query(
                uri, new String[]{android.provider.OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst()) {
                int idx = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME);
                if (idx >= 0 && !c.isNull(idx)) {
                    String name = c.getString(idx);
                    if (name != null && !name.isEmpty()) {
                        return name;
                    }
                }
            }
        } catch (Exception ignored) {
        }
        String fileName = uri.getLastPathSegment();
        if (fileName != null && fileName.contains("/")) {
            fileName = fileName.substring(fileName.lastIndexOf("/") + 1);
        }
        return fileName != null ? fileName : "未知文件";
    }

    /** 必须在主线程调用。 */
    private void setImpressOutlineDocLoaded(String content) {
        impressOutlineDocFileContent = content;
        updateImpressOutlineDocUi();
        Toast.makeText(activity, "文本已加载（" + content.length() + "字符）", Toast.LENGTH_SHORT).show();
    }

    /** 必须在主线程调用。 */
    private void setImpressOutlineDocLoadFailed(String reason) {
        impressOutlineDocFileContent = "";
        impressOutlineDocDisplayName = "";
        updateImpressOutlineDocUi();
        Toast.makeText(activity, reason, Toast.LENGTH_SHORT).show();
    }

    private void extractPdfText(Uri uri) {
        new Thread(() -> {
            File tmp = null;
            try {
                // 必须先用 app assets 初始化，否则 GlyphList 走 classpath 回退 → IOException → ExceptionInInitializerError 闪退
                PDFBoxResourceLoader.init(activity.getApplicationContext());
                long size = impressOutlineOpenableSize(uri);
                Log.i(TAG, "impress_outline_pdf_start uri=" + uri + " size=" + size);
                if (size > 120L * 1024 * 1024) {
                    activity.runOnUiThread(() -> Toast.makeText(activity, "文档超过120M，暂不支持", Toast.LENGTH_SHORT).show());
                    return;
                }
                try (InputStream is = activity.getContentResolver().openInputStream(uri)) {
                    tmp = new File(activity.getCacheDir(),
                            "impress_outline_pick_" + System.currentTimeMillis() + ".pdf");
                    try (FileOutputStream fos = new FileOutputStream(tmp)) {
                        byte[] buf = new byte[8192];
                        int n;
                        while ((n = is.read(buf)) > 0) {
                            fos.write(buf, 0, n);
                        }
                    }
                    Log.i(TAG, "impress_outline_pdf_tmp_size=" + tmp.length());
                    PDDocument pdf = PDDocument.load(tmp);
                    String text;
                    try {
                        text = new PDFTextStripper().getText(pdf);
                    } finally {
                        pdf.close();
                    }
                    String capped = text != null ? text : "";
                    if (capped.length() > 150000) {
                        capped = capped.substring(0, 150000);
                    }
                    final String result = capped;
                    activity.runOnUiThread(() -> {
                        if (result.isEmpty()) {
                            setImpressOutlineDocLoadFailed("未能从PDF提取文本（可能为扫描件）");
                        } else {
                            setImpressOutlineDocLoaded(result);
                        }
                    });
                }
            } catch (Throwable t) {
                // OOM/LinkageError 等 Error 也必须接住，否则默认 handler 直接杀进程（闪退）
                Log.e(TAG, "impress_outline_pdf_extract_fatal", t);
                final String reason = "PDF解析失败：" + (t.getMessage() != null
                        ? t.getMessage() : t.getClass().getSimpleName());
                activity.runOnUiThread(() -> setImpressOutlineDocLoadFailed(reason));
            } finally {
                if (tmp != null) {
                    tmp.delete();
                }
            }
        }).start();
    }

    private void extractDocxTextFromUri(Uri uri) {
        long size = impressOutlineOpenableSize(uri);
        if (size > 120L * 1024 * 1024) {
            Toast.makeText(activity, "文档超过120M，暂不支持", Toast.LENGTH_SHORT).show();
            return;
        }
        new Thread(() -> {
            try (InputStream is = activity.getContentResolver().openInputStream(uri)) {
                StringBuilder text = new StringBuilder();
                try (java.util.zip.ZipInputStream zis = new java.util.zip.ZipInputStream(is)) {
                    java.util.zip.ZipEntry entry;
                    byte[] buf = new byte[8192];
                    DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
                    factory.setNamespaceAware(true);
                    DocumentBuilder builder = factory.newDocumentBuilder();
                    while ((entry = zis.getNextEntry()) != null) {
                        if (entry.isDirectory() || !"word/document.xml".equals(entry.getName())) {
                            continue;
                        }
                        ByteArrayOutputStream baos = new ByteArrayOutputStream();
                        int n;
                        while ((n = zis.read(buf)) > 0) {
                            baos.write(buf, 0, n);
                        }
                        Document docXml = builder.parse(new ByteArrayInputStream(baos.toByteArray()));
                        NodeList ps = docXml.getElementsByTagNameNS(
                                "http://schemas.openxmlformats.org/wordprocessingml/2006/main", "p");
                        for (int i = 0; i < ps.getLength() && text.length() < 150000; i++) {
                            String para = extractDocxParagraphText((Element) ps.item(i));
                            if (text.length() > 0) {
                                text.append("\n");
                            }
                            text.append(para);
                        }
                        break;
                    }
                }
                String capped = text.length() > 150000 ? text.substring(0, 150000) : text.toString();
                final String result = capped;
                activity.runOnUiThread(() -> {
                    if (result.isEmpty()) {
                        setImpressOutlineDocLoadFailed("未能从Word文档提取文本");
                    } else {
                        setImpressOutlineDocLoaded(result);
                    }
                });
            } catch (Throwable t) {
                // 同 extractPdfText：Error 也必须接住，否则默认 handler 直接杀进程（闪退）
                Log.e(TAG, "impress_outline_docx_extract_fatal", t);
                final String reason = "Word文档解析失败：" + (t.getMessage() != null
                        ? t.getMessage() : t.getClass().getSimpleName());
                activity.runOnUiThread(() -> setImpressOutlineDocLoadFailed(reason));
            }
        }).start();
    }

    static String extractDocxParagraphText(Element p) {
        StringBuilder sb = new StringBuilder();
        NodeList ts = p.getElementsByTagNameNS(
                "http://schemas.openxmlformats.org/wordprocessingml/2006/main", "t");
        for (int i = 0; i < ts.getLength(); i++) {
            sb.append(ts.item(i).getTextContent());
        }
        return sb.toString();
    }

    /**
     * 提取 ODF（.odt/.ods/.odp）正文纯文本：ZIP 内的 content.xml，按 text:p 段落拼接。
     * 三种类型正文都落在 text:p 上（ODS 在 table:table-cell 内、ODP 在 draw:page 文本框内）。
     */
    private void extractOdfTextFromUri(Uri uri) {
        long size = impressOutlineOpenableSize(uri);
        if (size > 120L * 1024 * 1024) {
            Toast.makeText(activity, "文档超过120M，暂不支持", Toast.LENGTH_SHORT).show();
            return;
        }
        new Thread(() -> {
            try (InputStream is = activity.getContentResolver().openInputStream(uri)) {
                StringBuilder text = new StringBuilder();
                try (java.util.zip.ZipInputStream zis = new java.util.zip.ZipInputStream(is)) {
                    java.util.zip.ZipEntry entry;
                    byte[] buf = new byte[8192];
                    DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
                    factory.setNamespaceAware(true);
                    DocumentBuilder builder = factory.newDocumentBuilder();
                    while ((entry = zis.getNextEntry()) != null) {
                        if (entry.isDirectory() || !"content.xml".equals(entry.getName())) {
                            continue;
                        }
                        ByteArrayOutputStream baos = new ByteArrayOutputStream();
                        int n;
                        while ((n = zis.read(buf)) > 0) {
                            baos.write(buf, 0, n);
                        }
                        Document contentXml = builder.parse(new ByteArrayInputStream(baos.toByteArray()));
                        final String TEXT_NS = "urn:oasis:names:tc:opendocument:xmlns:text:1.0";
                        NodeList ps = contentXml.getElementsByTagNameNS(TEXT_NS, "p");
                        for (int i = 0; i < ps.getLength() && text.length() < 150000; i++) {
                            String para = extractOdfParagraphText((Element) ps.item(i), TEXT_NS);
                            if (!para.isEmpty()) {
                                if (text.length() > 0) {
                                    text.append("\n");
                                }
                                text.append(para);
                            }
                        }
                        break;
                    }
                }
                String capped = text.length() > 150000 ? text.substring(0, 150000) : text.toString();
                final String result = capped;
                activity.runOnUiThread(() -> {
                    if (result.isEmpty()) {
                        setImpressOutlineDocLoadFailed("未能从ODF文档提取文本");
                    } else {
                        setImpressOutlineDocLoaded(result);
                    }
                });
            } catch (Throwable t) {
                // 同 extractPdfText：Error 也必须接住，否则默认 handler 直接杀进程（闪退）
                Log.e(TAG, "impress_outline_odf_extract_fatal", t);
                final String reason = "ODF文档解析失败：" + (t.getMessage() != null
                        ? t.getMessage() : t.getClass().getSimpleName());
                activity.runOnUiThread(() -> setImpressOutlineDocLoadFailed(reason));
            }
        }).start();
    }

    /**
     * 拼接单个 text:p 段落文本：连续空格按 text:s text:c 展开，tab/换行还原，其余元素取文本内容。
     */
    static String extractOdfParagraphText(Element p, String textNs) {
        StringBuilder sb = new StringBuilder();
        NodeList children = p.getChildNodes();
        for (int i = 0; i < children.getLength(); i++) {
            Node c = children.item(i);
            if (c.getNodeType() == Node.TEXT_NODE) {
                sb.append(c.getTextContent());
            } else if (c.getNodeType() == Node.ELEMENT_NODE) {
                Element ce = (Element) c;
                String ns = ce.getNamespaceURI();
                String local = ce.getLocalName();
                if (textNs.equals(ns) && "s".equals(local)) {
                    int count = 1;
                    String cAttr = ce.getAttributeNS(textNs, "c");
                    if (cAttr != null && !cAttr.isEmpty()) {
                        try {
                            count = Integer.parseInt(cAttr);
                        } catch (NumberFormatException ignored) {
                        }
                    }
                    for (int k = 0; k < count; k++) {
                        sb.append(' ');
                    }
                } else if (textNs.equals(ns) && "tab".equals(local)) {
                    sb.append('\t');
                } else if (textNs.equals(ns) && "line-break".equals(local)) {
                    sb.append('\n');
                } else {
                    sb.append(ce.getTextContent());
                }
            }
        }
        return sb.toString();
    }

    // ========================================================================
    // Impress PPT Template Selection + Generation
    // ========================================================================

    private void loadImpressTemplateIndex() {
        try {
            templateIndex = TemplateIndex.load(activity);
            Log.i(TAG, "template_index_loaded count="
                    + (templateIndex != null ? templateIndex.getAllTemplates().size() : 0));
        } catch (Exception e) {
            Log.e(TAG, "template_index_load_failed", e);
            templateIndex = null;
        }
    }

    private void openImpressTemplateSelectSheet() {
        if (templateIndex == null) {
            loadImpressTemplateIndex();
        }
        if (templateIndex == null) {
            Toast.makeText(activity, "模板加载失败", Toast.LENGTH_SHORT).show();
            return;
        }
        impressTemplateStyleFilterIndex = 0;
        if (impressTemplateStyleFilter != null) {
            impressTemplateStyleFilter.setText(R.string.impress_template_filter_all);
        }
        populateImpressTemplateGrid();
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_TEMPLATE_SELECT);
    }

    private void populateImpressTemplateGrid() {
        if (templateIndex == null || impressTemplateGridContainer == null) {
            return;
        }
        List<org.libreoffice.androidlib.template.TemplateIndex.Template> templates
                = templateIndex.getAllTemplates();
        if (templates == null || templates.isEmpty()) {
            Toast.makeText(activity, "暂无可用模板", Toast.LENGTH_SHORT).show();
            return;
        }

        String filterId = null;
        if (impressTemplateStyleFilterIndex > 0
                && impressTemplateStyleFilterIndex < IMPRESS_TEMPLATE_FILTER_IDS.length) {
            filterId = IMPRESS_TEMPLATE_FILTER_IDS[impressTemplateStyleFilterIndex];
        }

        impressTemplateGridContainer.removeAllViews();
        selectedTemplateId = "";
        selectedTemplateCardView = null;
        updateTemplateGenerateButtonState();

        List<org.libreoffice.androidlib.template.TemplateIndex.Template> filtered = new ArrayList<>();
        for (org.libreoffice.androidlib.template.TemplateIndex.Template template : templates) {
            if (filterId == null || filterId.equals(template.id)) {
                filtered.add(template);
            }
        }
        if (filtered.isEmpty()) {
            Toast.makeText(activity, "该分类暂无模板", Toast.LENGTH_SHORT).show();
            return;
        }

        for (int i = 0; i < filtered.size(); i += 2) {
            LinearLayout row = new LinearLayout(activity);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setLayoutParams(new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT));

            addTemplateCard(row, filtered.get(i));
            if (i + 1 < filtered.size()) {
                addTemplateCard(row, filtered.get(i + 1));
            } else {
                Space spacer = new Space(activity);
                spacer.setLayoutParams(new LinearLayout.LayoutParams(0,
                        LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
                row.addView(spacer);
            }
            impressTemplateGridContainer.addView(row);
        }

        Log.i(TAG, "impress_template_select_open templates=" + filtered.size()
                + " filterIndex=" + impressTemplateStyleFilterIndex);
    }

    private void addTemplateCard(LinearLayout row,
                                 org.libreoffice.androidlib.template.TemplateIndex.Template template) {
        View card = activity.getLayoutInflater().inflate(
                R.layout.lolib_item_impress_template_card, row, false);
        if (card == null) return;

        ImageView coverImage = card.findViewById(R.id.template_cover_image);
        TextView nameText = card.findViewById(R.id.template_name);

        nameText.setText(template.name);

        // Load cover image from assets
        String coverPath = "templates/impress/" + template.coverImage;
        try {
            InputStream is = activity.getAssets().open(coverPath);
            android.graphics.Bitmap bmp = android.graphics.BitmapFactory.decodeStream(is);
            is.close();
            if (bmp != null) {
                coverImage.setImageBitmap(bmp);
            }
        } catch (IOException e) {
            Log.w(TAG, "template_cover_load_failed path=" + coverPath, e);
        }

        // Card selection highlight
        card.setOnClickListener(v -> {
            deselectAllTemplateCards();
            card.setBackgroundResource(R.drawable.lolib_bg_impress_template_card_selected);
            selectedTemplateId = template.id;
            selectedTemplateCardView = card;
            updateTemplateGenerateButtonState();
            Log.i(TAG, "template_selected id=" + template.id + " name=" + template.name);
        });

        row.addView(card);
    }

    private void deselectAllTemplateCards() {
        if (impressTemplateGridContainer == null) return;
        for (int r = 0; r < impressTemplateGridContainer.getChildCount(); r++) {
            View row = impressTemplateGridContainer.getChildAt(r);
            if (row instanceof LinearLayout) {
                for (int c = 0; c < ((LinearLayout) row).getChildCount(); c++) {
                    View card = ((LinearLayout) row).getChildAt(c);
                    if (card.findViewById(R.id.template_name) != null) {
                        card.setBackgroundResource(R.drawable.lolib_bg_typeset_card);
                    }
                }
            }
        }
        selectedTemplateCardView = null;
    }

    private void onTemplateSelected() {
        if (selectedTemplateId.isEmpty()) return;

        if (impressOutlineSlidesJson == null || impressOutlineSlidesJson.length() == 0) {
            impressOutlineSlidesJson = collectOutlineCardsJson();
        }

        if (impressOutlineSlidesJson == null || impressOutlineSlidesJson.length() == 0) {
            Toast.makeText(activity, "没有可生成的大纲", Toast.LENGTH_SHORT).show();
            return;
        }

        startPptGeneration();
    }

    private JSONArray collectOutlineCardsJson() {
        JSONArray slides = new JSONArray();
        LinearLayout container = impressOutlineCardContainer;
        if (container == null) return slides;

        try {
            int slideIndex = 0;
            for (int i = 0; i < container.getChildCount(); i++) {
                View card = container.getChildAt(i);
                if (card == null) continue;

                EditText titleInput = card.findViewById(R.id.impress_outline_card_title);
                if (titleInput == null) continue;

                slideIndex++;
                JSONObject slide = new JSONObject();
                slide.put("page", slideIndex);
                slide.put("title", titleInput.getText() != null ? titleInput.getText().toString() : "");
                EditText contentInput = card.findViewById(R.id.impress_outline_card_content);
                TextView typeTag = card.findViewById(R.id.impress_outline_card_type_tag);
                slide.put("content", contentInput != null && contentInput.getText() != null
                        ? contentInput.getText().toString() : "");

                String typeKey = typeTag != null && typeTag.getTag() instanceof String
                        ? (String) typeTag.getTag()
                        : null;
                if (typeKey == null || typeKey.isEmpty()) {
                    String label = typeTag != null && typeTag.getText() != null
                            ? typeTag.getText().toString() : "";
                    if (label.contains("封面")) typeKey = "cover";
                    else if (label.contains("目录")) typeKey = "toc";
                    else if (label.contains("章节")) typeKey = "section_divider";
                    else if (label.contains("结尾")) typeKey = "end";
                    else typeKey = "section";
                }
                slide.put("type", typeKey);

                slides.put(slide);
            }
        } catch (JSONException e) {
            Log.e(TAG, "collect_outline_cards_json_error", e);
        }
        return slides;
    }

    private void startPptGeneration() {
        if (impressOutlineSlidesJson == null || impressOutlineSlidesJson.length() == 0) {
            Toast.makeText(activity, "没有可生成的大纲", Toast.LENGTH_SHORT).show();
            return;
        }
        if (selectedTemplateId == null || selectedTemplateId.isEmpty()) {
            Toast.makeText(activity, "请先选择模板", Toast.LENGTH_SHORT).show();
            Log.w(TAG, "ppt_generation_start_blocked reason=no_template_selected");
            return;
        }

        pptGenerationTemplateId = selectedTemplateId;

        // Calculate batches:
        //   batch 0: cover (slide 0)
        //   batch 1: toc (slide 1, if present)
        //   batch 2..N-2: each section (section slides)
        //   batch N-1: end (last slide)
        int slideCount = impressOutlineSlidesJson.length();
        generateTotalBatches = slideCount;
        generateCurrentBatch = 0;
        generateBatchAttempt = 0;
        generateFailedBatchCount = 0;
        generateAccumulatedByOutlineIndex.clear();

        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_GENERATING_PPT);
        updatePptGenerationProgress(0, generateTotalBatches, "");

        Log.i(TAG, "ppt_generation_start slides=" + slideCount
                + " batches=" + generateTotalBatches
                + " template=" + pptGenerationTemplateId);

        startPptGenerationBatch(0);
    }

    private void updatePptGenerationProgress(int batchIndex, int totalBatches, String slideTitle) {
        if (impressOutlineGeneratingPptText != null) {
            String title = slideTitle != null ? slideTitle.trim() : "";
            if (!title.isEmpty()) {
                impressOutlineGeneratingPptText.setText(
                        activity.getString(R.string.impress_generate_progress_title,
                                batchIndex + 1, totalBatches, title));
            } else {
                impressOutlineGeneratingPptText.setText(
                        activity.getString(R.string.impress_generate_progress, batchIndex + 1, totalBatches));
            }
        }
        if (impressOutlineGeneratingPptProgress != null && totalBatches > 0) {
            impressOutlineGeneratingPptProgress.setIndeterminate(false);
            int progress = Math.min(100, (batchIndex * 100) / totalBatches);
            impressOutlineGeneratingPptProgress.setProgress(progress);
        }
    }

    private void startPptGenerationBatch(int batchIndex) {
        if (batchIndex >= generateTotalBatches) {
            onPptGenerationComplete();
            return;
        }

        String requestId = "impress-generate-" + java.util.UUID.randomUUID().toString();
        generateActiveRequestId = requestId;
        generateCurrentBatch = batchIndex;

        String slideTitle = "";
        try {
            JSONObject slide = impressOutlineSlidesJson.getJSONObject(batchIndex);
            slideTitle = slide.optString("title", "");
            updatePptGenerationProgress(batchIndex, generateTotalBatches, slideTitle);
            if (impressOutlineGeneratingPptDetail != null) {
                impressOutlineGeneratingPptDetail.setText(R.string.impress_generating_ppt_detail);
            }

            String slideType = slide.optString("type", "section");
            if ("section_divider".equals(slideType)) {
                accumulateSectionDividerFromOutline(batchIndex);
                Log.i(TAG, "ppt_generation_batch_skip_ai type=section_divider batch="
                        + (batchIndex + 1) + "/" + generateTotalBatches);
                advanceToNextBatch();
                return;
            }

            JSONArray batchSlides = new JSONArray();
            batchSlides.put(slide);

            JSONObject request = new JSONObject();
            request.put("requestId", requestId);
            request.put("taskType", AiChatCoordinator.MODE_IMPRESS_GENERATE);
            request.put("templateId", pptGenerationTemplateId);
            request.put("batchIndex", batchIndex);
            request.put("totalBatches", generateTotalBatches);
            request.put("batchSlides", batchSlides);

            // Also include full outline slides for AI context
            request.put("outlineSlides", impressOutlineSlidesJson);

            sendRequest(request);
            Log.i(TAG, "ppt_generation_batch_start requestId=" + requestId
                    + " batch=" + (batchIndex + 1) + "/" + generateTotalBatches
                    + " slide=" + slide.optString("type", "") + " " + slide.optString("title", ""));
        } catch (JSONException e) {
            Log.e(TAG, "ppt_generation_batch_error", e);
            Toast.makeText(activity, "批次请求构建失败", Toast.LENGTH_SHORT).show();
            onPptGenerationComplete();
        }
    }

    public void onImpressGenerateDone(String requestId, String text) {
        if (!requestId.equals(generateActiveRequestId)) return;

        if (text == null || text.isEmpty()) {
            StringBuilder cached = cachedResponse(requestId);
            if (cached != null && cached.length() > 0) {
                text = cached.toString();
                Log.i(TAG, "ppt_generate_recovered_from_cache requestId=" + requestId
                        + " chars=" + text.length());
            }
        }

        if (text == null || text.isEmpty()) {
            Log.w(TAG, "ppt_generate_done_empty requestId=" + requestId
                    + " batch=" + (generateCurrentBatch + 1) + "/" + generateTotalBatches);
            activity.runOnUiThread(() -> handlePptGenerateBatchFailure("empty_response"));
            return;
        }

        Log.i(TAG, "ppt_generate_done requestId=" + requestId
                + " batch=" + (generateCurrentBatch + 1) + "/" + generateTotalBatches
                + " responseChars=" + text.length());

        try {
            String cleanJson = text.trim();
            if (cleanJson.startsWith("```")) {
                cleanJson = cleanJson.replaceAll("(?s)^```(?:json)?\\s*", "")
                        .replaceAll("\\s*```$", "");
            }
            cleanJson = sanitizeImpressGenerateJson(cleanJson);
            JSONObject aiResult = new JSONObject(cleanJson);
            JSONArray aiSlides = aiResult.optJSONArray("slides");

            if (aiSlides == null || aiSlides.length() == 0) {
                Log.w(TAG, "ppt_generate_no_slides_in_response batch=" + (generateCurrentBatch + 1));
                activity.runOnUiThread(() -> handlePptGenerateBatchFailure("no_slides"));
                return;
            }

            if (aiSlides.length() > 1) {
                Log.w(TAG, "ppt_generate_multi_slides_truncated count=" + aiSlides.length()
                        + " batch=" + (generateCurrentBatch + 1));
            }

            accumulateGeneratedSlide(aiSlides.getJSONObject(0));
            activity.runOnUiThread(this::advanceToNextBatch);
        } catch (JSONException e) {
            Log.e(TAG, "ppt_generate_parse_error reason=" + e.getMessage()
                    + " batch=" + (generateCurrentBatch + 1) + "/" + generateTotalBatches);
            activity.runOnUiThread(() -> handlePptGenerateBatchFailure("parse_error"));
        }
    }

    /**
     * 单批 AI 失败时不中断整体生成：用大纲原始内容兜底，继续下一批。
     */
    void handlePptGenerateBatchFailure(String reason) {
        if (generateCurrentBatch < 0 || generateCurrentBatch >= generateTotalBatches) {
            advanceToNextBatch();
            return;
        }
        try {
            accumulateOutlineSlideFallback(generateCurrentBatch);
            Log.w(TAG, "ppt_generate_batch_fallback reason=" + reason
                    + " batch=" + (generateCurrentBatch + 1) + "/" + generateTotalBatches);
        } catch (JSONException e) {
            Log.e(TAG, "ppt_generate_fallback_error batch=" + (generateCurrentBatch + 1), e);
        }
        // 保持生成中状态，不要退回大纲完成页
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_GENERATING_PPT);
        advanceToNextBatch();
    }

    private void accumulateOutlineSlideFallback(int batchIndex) throws JSONException {
        if (impressOutlineSlidesJson == null || batchIndex >= impressOutlineSlidesJson.length()) {
            throw new JSONException("outline slide missing at index " + batchIndex);
        }
        JSONObject outlineSlide = impressOutlineSlidesJson.getJSONObject(batchIndex);
        if ("section_divider".equals(outlineSlide.optString("type", ""))) {
            accumulateSectionDividerFromOutline(batchIndex);
            return;
        }
        JSONObject fallback = new JSONObject();
        fallback.put("page", batchIndex + 1);
        fallback.put("type", outlineSlide.optString("type", "section"));
        fallback.put("title", outlineSlide.optString("title", ""));
        fallback.put("subtitle", "");

        String content = outlineSlide.optString("content", "");
        fallback.put("content", content);

        JSONArray points = new JSONArray();
        JSONArray detailed = new JSONArray();
        if (!content.isEmpty()) {
            String[] lines = content.split("\n");
            for (String line : lines) {
                String trimmed = line.trim();
                if (trimmed.isEmpty()) continue;
                points.put(trimmed);
                detailed.put("");
            }
        }
        fallback.put("content_points", points);
        fallback.put("detailed_content", detailed);

        accumulateGeneratedSlide(fallback);
        Log.i(TAG, "ppt_slide_outline_fallback index=" + (batchIndex + 1)
                + " title=" + outlineSlide.optString("title", ""));
    }

    /**
     * 修复 AI 常见非法 JSON，如 {@code "subtitle":,}。
     */
    private static String sanitizeImpressGenerateJson(String json) {
        if (json == null || json.isEmpty()) return json;
        return json.replaceAll("\"\\s*:\\s*,", "\":\"\",")
                .replaceAll("\"\\s*:\\s*\\}", "\":\"\"}")
                .replaceAll("\"\\s*:\\s*\n\\s*,", "\":\"\",");
    }

    private void accumulateSectionDividerFromOutline(int batchIndex) throws JSONException {
        if (impressOutlineSlidesJson == null || batchIndex >= impressOutlineSlidesJson.length()) {
            throw new JSONException("outline slide missing at index " + batchIndex);
        }
        JSONObject outlineSlide = impressOutlineSlidesJson.getJSONObject(batchIndex);
        JSONObject divider = new JSONObject();
        divider.put("page", batchIndex + 1);
        divider.put("type", "section_divider");
        divider.put("title", outlineSlide.optString("title", ""));
        divider.put("content", outlineSlide.optString("content", ""));
        generateAccumulatedByOutlineIndex.put(batchIndex, divider);
        Log.i(TAG, "ppt_slide_divider_accumulated index=" + (batchIndex + 1)
                + " title=" + outlineSlide.optString("title", ""));
    }

    private void accumulateGeneratedSlide(JSONObject slide) throws JSONException {
        generateAccumulatedByOutlineIndex.put(generateCurrentBatch, slide);
        Log.i(TAG, "ppt_slide_accumulated index=" + (generateCurrentBatch + 1)
                + " type=" + slide.optString("type", "section")
                + " title=" + slide.optString("title", ""));
    }

    private void assemblePresentation() {
        if (templateIndex == null || pptGenerationTemplateId.isEmpty()) {
            Log.e(TAG, "ppt_template_fill_error reason=no_template id=" + pptGenerationTemplateId);
            activity.runOnUiThread(() -> {
                Toast.makeText(activity, "未选择模板", Toast.LENGTH_SHORT).show();
                setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_COMPLETED);
            });
            return;
        }
        if (generateAccumulatedByOutlineIndex.isEmpty()) {
            Log.e(TAG, "ppt_template_fill_error reason=no_slide_content");
            activity.runOnUiThread(() -> {
                Toast.makeText(activity, "没有可写入的幻灯片内容", Toast.LENGTH_SHORT).show();
                setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_COMPLETED);
            });
            return;
        }

        org.libreoffice.androidlib.template.TemplateIndex.Template tmpl =
                templateIndex.findById(pptGenerationTemplateId);
        if (tmpl == null) {
            Log.e(TAG, "ppt_template_fill_error reason=template_not_found id=" + pptGenerationTemplateId);
            activity.runOnUiThread(() -> {
                Toast.makeText(activity, "模板不存在", Toast.LENGTH_SHORT).show();
                setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_COMPLETED);
            });
            return;
        }

        activity.runOnUiThread(() -> {
            if (impressOutlineGeneratingPptDetail != null) {
                impressOutlineGeneratingPptDetail.setText(R.string.impress_ppt_filling);
            }
            if (impressOutlineGeneratingPptProgress != null) {
                impressOutlineGeneratingPptProgress.setProgress(100);
            }
        });

        final int token = ++generation;
        final String templateId = pptGenerationTemplateId;
        final JSONArray outline = impressOutlineSlidesJson;
        final Map<Integer, JSONObject> generated = new HashMap<>(generateAccumulatedByOutlineIndex);
        final String assetPath = "templates/impress/" + tmpl.file;
        final String coverTitle = !impressCreationTitle.isEmpty()
                ? impressCreationTitle : extractImpressCoverTitle();
        new Thread(() -> {
            try {
                org.libreoffice.androidlib.template.TemplateSlideCatalog catalog =
                        org.libreoffice.androidlib.template.TemplateSlideCatalog.load(
                                activity, assetPath);
                java.util.List<org.libreoffice.androidlib.template.ImpressSlidePlanner.PlannedSlide> plan =
                        org.libreoffice.androidlib.template.ImpressSlidePlanner.build(
                                catalog, templateIndex, templateId, outline, generated);
                if (plan.isEmpty()) {
                    throw new IOException("slide plan is empty");
                }
                File outputFile = buildImpressOutputFile(coverTitle, tmpl.name);
                try {
                    PptxTemplateFiller.fillAndAssemble(activity, assetPath, plan, outputFile,
                            catalog.getOriginalSlideCount());
                    if (outputFile.length() == 0) throw new IOException("Empty PPTX");
                } catch (Exception error) {
                    outputFile.delete();
                    throw error;
                }
                Log.i(TAG, "ppt_template_filled path=" + outputFile.getAbsolutePath()
                        + " slides=" + plan.size());
                activity.runOnUiThread(() -> {
                    if (token == generation && !activity.isDestroyed() && !activity.isFinishing()) {
                        showImpressGenerationSuccessDialog(outputFile);
                    } else {
                        outputFile.delete();
                    }
                });
            } catch (Exception e) {
                Log.e(TAG, "ppt_template_fill_error reason=" + e.getMessage(), e);
                activity.runOnUiThread(() -> {
                    if (token == generation && !activity.isDestroyed() && !activity.isFinishing())
                        showImpressGenerationErrorDialog(e);
                });
            }
        }, "cool-ai-ppt-fill").start();
    }

    private String extractImpressCoverTitle() {
        try {
            if (impressOutlineSlidesJson != null && impressOutlineSlidesJson.length() > 0) {
                JSONObject first = impressOutlineSlidesJson.getJSONObject(0);
                String title = first.optString("title", "");
                if (!title.isEmpty()) return title;
            }
            JSONObject generated = generateAccumulatedByOutlineIndex.get(0);
            if (generated != null) {
                return generated.optString("title", "AI生成PPT");
            }
        } catch (JSONException ignored) {
        }
        return "AI生成PPT";
    }

    private File buildImpressOutputFile(String coverTitle, String templateName) throws IOException {
        if (hostDialog != null) return File.createTempFile("presentation-", ".pptx", activity.getCacheDir());
        String safeTitle = sanitizeImpressFileName(coverTitle);
        if (safeTitle.isEmpty()) safeTitle = "AI生成PPT";
        String safeTemplate = sanitizeImpressFileName(templateName);
        if (safeTemplate.isEmpty()) safeTemplate = "模板";
        String baseName = !impressCreationTitle.isEmpty() ? safeTitle : safeTitle + "_" + safeTemplate;
        File dir = activity.getCacheDir();
        File candidate = new File(dir, baseName + ".pptx");
        int suffix = 2;
        while (candidate.exists()) {
            candidate = new File(dir, baseName + "_" + suffix + ".pptx");
            suffix++;
        }
        return candidate;
    }

    private static String sanitizeImpressFileName(String name) {
        if (name == null) return "";
        String cleaned = name.trim()
                .replace("：", "-")
                .replace("？", "")
                .replace("?", "")
                .replace(":", "-")
                .replaceAll("[\\\\/:*?\"<>|]", "")
                .replaceAll("\\s+", " ");
        if (cleaned.length() > 40) {
            cleaned = cleaned.substring(0, 40);
        }
        return cleaned;
    }

    private void advanceToNextBatch() {
        generateBatchAttempt = 0;
        int nextBatch = generateCurrentBatch + 1;
        if (nextBatch < generateTotalBatches) {
            startPptGenerationBatch(nextBatch);
        } else {
            onPptGenerationComplete();
        }
    }

    private void onPptGenerationComplete() {
        generateActiveRequestId = "";
        Log.i(TAG, "ppt_generation_complete accumulated="
                + generateAccumulatedByOutlineIndex.size()
                + " failedBatches=" + generateFailedBatchCount);
        if (generateFailedBatchCount > 0) {
            Toast.makeText(activity,
                    activity.getString(R.string.impress_generate_partial_done, generateFailedBatchCount),
                    Toast.LENGTH_LONG).show();
        }
        assemblePresentation();
    }

    public void startFromHome(String userInput, String raw) {
        if (impressOutlinePanel == null) {
            setupImpressOutlineDialog();
        }
        if (impressOutlinePanel == null || impressOutlineOverlay == null) {
            Log.w(TAG, "ai_impress_new_ppt_abort reason=dialog_missing");
            return;
        }
        // Reuse the outline and template steps without creating an empty file.
        impressOutlineInputType = "quick";
        impressCreationTitle = "";
        try {
            JSONObject options = raw == null || raw.isEmpty() ? new JSONObject() : new JSONObject(raw);
            impressOutlineInputType = options.optString("inputType", "quick");
            impressOutlinePageIndex = Math.max(0, Math.min(3, options.optInt("pageIndex", 1)));
            impressOutlineAudienceIndex = Math.max(0, Math.min(4, options.optInt("audienceIndex", 0)));
            impressOutlineStyleIndex = Math.max(0, Math.min(5, options.optInt("styleIndex", 4)));
            impressCreationTitle = options.optString("title", "").trim();
        } catch (JSONException e) {
            Log.w(TAG, "ai_impress_create_options_invalid", e);
        }
        impressOutlineLastInput = userInput == null ? "" : userInput;
        if (impressOutlineQuickInput != null) {
            impressOutlineQuickInput.setText(impressOutlineLastInput);
        }
        if (impressOutlinePasteInput != null) impressOutlinePasteInput.setText(impressOutlineLastInput);
        if ("document".equals(impressOutlineInputType)) {
            impressOutlineDocFileContent = impressOutlineLastInput;
            impressOutlineDocDisplayName = "新建演示来源文档";
        }
        switchImpressOutlineInputType(impressOutlineInputType);
        refreshImpressOutlinePillLabels();
        if (hostDialog == null) impressOutlineOverlay.setVisibility(View.VISIBLE);
        impressOutlinePanel.setVisibility(View.VISIBLE);
        impressOutlinePanel.post(this::positionImpressOutlineDialogCenter);
        setImpressOutlineDialogState(IMPRESS_OUTLINE_STATE_GENERATING);
        Log.i(TAG, "ai_impress_new_ppt_start chars=" + impressOutlineLastInput.length()
                + " taskType=" + AiChatCoordinator.MODE_IMPRESS_OUTLINE);
        startImpressOutlineRequest(impressOutlineLastInput);
    }
}
