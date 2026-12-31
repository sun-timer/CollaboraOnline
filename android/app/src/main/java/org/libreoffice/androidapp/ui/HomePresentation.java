package org.libreoffice.androidapp.ui;

import android.app.Dialog;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.Toast;

import androidx.constraintlayout.widget.ConstraintLayout;

import org.json.JSONArray;
import org.json.JSONObject;
import org.libreoffice.androidlib.PresentationController;
import org.libreoffice.androidlib.R;
import org.libreoffice.androidlib.ai.AiChatCoordinator;
import org.libreoffice.androidlib.ai.AiModelConfigStore;
import org.libreoffice.androidlib.ai.AiRequestManager;
import org.libreoffice.androidlib.ai.AiRequestSession;

import java.io.File;

/** Run the shared presentation wizard over the home screen, without opening a document. */
final class HomePresentation extends PresentationController {
    private final LibreOfficeUIActivity home;
    private final Dialog dialog;
    private final AiRequestManager requests = new AiRequestManager();
    private AiRequestSession active;
    private final String fileName;

    HomePresentation(LibreOfficeUIActivity home, String fileName) {
        this(home, fileName, new Dialog(home));
    }

    private HomePresentation(LibreOfficeUIActivity home, String fileName, Dialog dialog) {
        super(home, dialog);
        this.home = home;
        this.fileName = fileName;
        this.dialog = dialog;
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        ConstraintLayout root = new ConstraintLayout(home);
        View panel = home.getLayoutInflater().inflate(R.layout.lolib_dialog_impress_outline, root, false);
        panel.setId(R.id.impress_outline_panel);
        root.addView(panel);
        dialog.setContentView(root);
        dialog.setOnCancelListener(d -> dismissImpressOutlineDialog());
        dialog.setOnDismissListener(d -> home.onPresentationClosed(this));
        Window window = dialog.getWindow();
        window.setBackgroundDrawableResource(android.R.color.transparent);
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
    }

    void show(String input, String options) {
        dialog.show();
        dialog.getWindow().setLayout(WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT);
        startFromHome(input, options);
    }

    @Override protected boolean modelReady() {
        String error = AiModelConfigStore.validateConfigured(home, AiModelConfigStore.MODEL_BASE);
        if (error.isEmpty()) return true;
        Toast.makeText(home, error, Toast.LENGTH_LONG).show();
        return false;
    }

    @Override protected void cancelAiRequest(String id) {
        if (active != null) active.cancel();
        active = null;
    }

    @Override protected void sendRequest(JSONObject request) {
        String id = request.optString("requestId");
        boolean outline = AiChatCoordinator.MODE_IMPRESS_OUTLINE.equals(request.optString("taskType"));
        AiRequestSession session = new AiRequestSession();
        active = session;
        new Thread(() -> {
            try {
                AiModelConfigStore.Form config = AiModelConfigStore.loadForm(home, AiModelConfigStore.MODEL_BASE, "", "");
                JSONArray messages = outline
                        ? AiChatCoordinator.buildImpressOutlineMessages(request.optString("inputType"),
                                request.optString("userInput"), request.optInt("pageRange"),
                                request.optString("audience"), request.optString("style"))
                        : AiChatCoordinator.buildImpressGenerateMessages(request.optJSONArray("batchSlides"),
                                request.optJSONArray("outlineSlides"), request.optString("templateId"),
                                request.optInt("batchIndex"), request.optInt("totalBatches"));
                if (session.isCancelled()) return;
                requests.execute(id, AiRequestManager.normalizeEndpoint(config.url, "/chat/completions"),
                        config.apiKey.trim(), config.modelName.trim(), messages,
                        AiModelConfigStore.loadSamplingParams(home, AiModelConfigStore.MODEL_BASE), session,
                        new AiRequestManager.Callback() {
                            @Override public String sanitizePayload(String key, Object raw, String stage) {
                                return AiRequestManager.sanitizeAiTextPayload(key, raw, stage);
                            }
                            @Override public void onStreamingState(String key) {}
                            @Override public void onStreamDelta(String key, String delta) {
                                if (outline) previewOutlineDelta(key, delta);
                            }
                            @Override public void onDone(String key, String text) {
                                deliver(session, () -> {
                                    if (outline) onImpressOutlineDone(key, text);
                                    else onImpressGenerateDone(key, text);
                                });
                            }
                            @Override public void onError(String key, String code, String message) {
                                deliver(session, () -> failRequest(key, "请检查网络和模型配置后重试"));
                            }
                        });
            } catch (Exception e) {
                deliver(session, () -> failRequest(id, "请检查生成选项后重试"));
            }
        }, "home-presentation").start();
    }

    private void deliver(AiRequestSession session, Runnable result) {
        home.runOnUiThread(() -> {
            if (active != session || !dialog.isShowing() || home.isDestroyed() || home.isFinishing()) return;
            active = null;
            result.run();
        });
    }

    @Override protected void showImpressGenerationSuccessDialog(File file) {
        dismissImpressOutlineDialog();
        home.saveGeneratedPresentation(file, fileName);
    }

    @Override protected void showImpressGenerationErrorDialog(Exception error) {
        returnToOutline();
        Toast.makeText(home, "演示生成失败，请重新选择模板后重试", Toast.LENGTH_LONG).show();
    }
}
