package org.libreoffice.androidlib.ai;

import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URI;
import java.net.URISyntaxException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

public class AiRequestManager {
    private static final String TAG = "AiRequestManager";

    public static String normalizeEndpoint(String rawUrl, String targetSuffix) {
        if (rawUrl == null || targetSuffix == null || targetSuffix.trim().isEmpty()) return "";
        String raw = rawUrl.trim();
        if (raw.isEmpty()) return "";
        try {
            URI uri = new URI(raw);
            if (uri.getScheme() == null || uri.getRawAuthority() == null
                    || !("http".equalsIgnoreCase(uri.getScheme()) || "https".equalsIgnoreCase(uri.getScheme()))) {
                return "";
            }
            String path = uri.getRawPath() == null ? "" : uri.getRawPath();
            while (path.endsWith("/") && !path.isEmpty()) {
                path = path.substring(0, path.length() - 1);
            }
            String suffix = targetSuffix.startsWith("/") ? targetSuffix : "/" + targetSuffix;
            if (!path.endsWith(suffix)) {
                java.util.regex.Matcher version = java.util.regex.Pattern
                        .compile("(/v\\d+)(?:/.*)?$").matcher(path);
                if (version.find()) {
                    path = path.substring(0, version.start(1) + version.group(1).length());
                } else {
                    if (path.isEmpty()) path = "";
                    path += "/v1";
                }
                path += suffix;
            }
            StringBuilder result = new StringBuilder(uri.getScheme()).append("://")
                    .append(uri.getRawAuthority()).append(path);
            if (uri.getRawQuery() != null) result.append('?').append(uri.getRawQuery());
            if (uri.getRawFragment() != null) result.append('#').append(uri.getRawFragment());
            return result.toString();
        } catch (URISyntaxException e) {
            Log.w(TAG, "ai_endpoint_invalid");
            return "";
        }
    }

    public static String sanitizeAiTextPayload(String requestId, Object raw, String stage) {
        if (raw == null || raw == JSONObject.NULL) {
            Log.d(TAG, "ai_delta_null_filtered requestId=" + requestId + " stage=" + stage);
            return "";
        }
        String text = raw instanceof String ? (String) raw : String.valueOf(raw);
        if (text == null) {
            Log.d(TAG, "ai_delta_null_filtered requestId=" + requestId + " stage=" + stage);
            return "";
        }
        String trimmed = text.trim();
        if ("null".equalsIgnoreCase(trimmed)) {
            Log.d(TAG, "ai_delta_null_filtered requestId=" + requestId + " stage=" + stage);
            return "";
        }
        return "stream_delta".equals(stage) || "native_stream_event".equals(stage) ? text : trimmed;
    }

    public interface Callback {
        String sanitizePayload(String requestId, Object raw, String stage);

        void onStreamingState(String requestId);

        void onStreamDelta(String requestId, String delta) throws JSONException;

        void onDone(String requestId, String fullText) throws JSONException;

        void onError(String requestId, String code, String message);
    }

    /** 图片生成回调（非流式，返回 base64 列表） */
    public interface ImageGenCallback {
        void onImages(List<String> base64List);
        void onError(String code, String message);
    }

    public void execute(String requestId, String endpoint, String apiKey, String model, JSONArray messages,
            AiRequestSession session, Callback callback) {
        execute(requestId, endpoint, apiKey, model, messages, null, session, callback);
    }

    public void execute(String requestId, String endpoint, String apiKey, String model, JSONArray messages,
            AiModelConfigStore.SamplingParams sampling, AiRequestSession session, Callback callback) {
        HttpURLConnection connection = null;
        StringBuilder fullText = new StringBuilder();
        StringBuilder nonSseResponse = new StringBuilder();
        boolean sawSsePayload = false;
        boolean sawCompleteMessage = false;
        java.util.concurrent.atomic.AtomicBoolean terminal = new java.util.concurrent.atomic.AtomicBoolean(false);
        try {
            URL url = new URL(endpoint);
            connection = (HttpURLConnection) url.openConnection();
            session.bindConnection(connection);
            connection.setRequestMethod("POST");
            connection.setConnectTimeout(30000);
            connection.setReadTimeout(30000);
            connection.setDoOutput(true);
            connection.setRequestProperty("Content-Type", "application/json; charset=UTF-8");
            connection.setRequestProperty("Accept", "text/event-stream");
            if (apiKey != null && !apiKey.trim().isEmpty()) {
                connection.setRequestProperty("Authorization", "Bearer " + apiKey.trim());
            }

            JSONObject body = new JSONObject();
            body.put("model", model);
            body.put("stream", true);
            body.put("messages", messages);
            if (sampling != null) {
                AiModelConfigStore.applySamplingToBody(body, sampling);
            }

            byte[] requestBody = body.toString().getBytes(StandardCharsets.UTF_8);
            connection.getOutputStream().write(requestBody);

            int statusCode = connection.getResponseCode();
            if (statusCode < 200 || statusCode >= 300) {
                String errorText = readStreamAsText(connection.getErrorStream());
                finishError(session, terminal, callback, requestId, "http_" + statusCode,
                        errorText.isEmpty() ? "AI request failed" : limitErrorText(errorText));
                return;
            }

            BufferedReader reader = new BufferedReader(
                    new InputStreamReader(connection.getInputStream(), StandardCharsets.UTF_8));
            String line;
            while ((line = reader.readLine()) != null) {
                if (session.isCancelled()) {
                    return;
                }

                line = line.trim();
                if (!line.startsWith("data:")) {
                    if (!sawSsePayload && !line.startsWith(":")) {
                        if (nonSseResponse.length() > 0) nonSseResponse.append('\n');
                        nonSseResponse.append(line);
                    }
                    continue;
                }

                String data = line.substring("data:".length()).trim();
                if (data.isEmpty()) {
                    continue;
                }
                sawSsePayload = true;

                if ("[DONE]".equals(data)) {
                    finishDone(session, terminal, callback, requestId, fullText.toString());
                    return;
                }

                try {
                    JSONObject chunk = new JSONObject(data);
                    JSONObject providerError = chunk.optJSONObject("error");
                    if (providerError != null) {
                        finishError(session, terminal, callback, requestId, "provider_error",
                                providerError.optString("message", "AI provider returned an error"));
                        return;
                    }
                    JSONArray choices = chunk.optJSONArray("choices");
                    if (choices == null || choices.length() == 0) {
                        continue;
                    }

                    JSONObject choice = choices.optJSONObject(0);
                    if (choice == null) {
                        continue;
                    }

                    Object finishReasonValue = choice.opt("finish_reason");
                    String finishReason = finishReasonValue instanceof String
                            ? (String) finishReasonValue : "";

                    Object deltaRaw = null;
                    JSONObject deltaObj = choice.optJSONObject("delta");
                    if (deltaObj != null && deltaObj.has("content")) {
                        deltaRaw = deltaObj.opt("content");
                    }
                    if (deltaRaw == null) {
                        JSONObject messageObj = choice.optJSONObject("message");
                        if (messageObj != null && messageObj.has("content")) {
                            Object messageRaw = messageObj.opt("content");
                            String messageText = callback.sanitizePayload(requestId, messageRaw, "stream_message");
                            if (!messageText.isEmpty()) {
                                if (fullText.length() == 0) {
                                    deltaRaw = messageRaw;
                                } else {
                                    fullText.setLength(0);
                                    fullText.append(messageText);
                                    sawCompleteMessage = true;
                                }
                            }
                        }
                    }
                    if (deltaRaw == null && choice.has("text")) {
                        deltaRaw = choice.opt("text");
                    }
                    String delta = callback.sanitizePayload(requestId, deltaRaw, "stream_delta");
                    if (!delta.isEmpty() && !sawCompleteMessage) {
                        if (session.shouldEmitStreamingState()) {
                            callback.onStreamingState(requestId);
                        }
                        fullText.append(delta);
                        callback.onStreamDelta(requestId, delta);
                    }
                    if (!finishReason.isEmpty()) {
                        if ("length".equals(finishReason)) {
                            Log.w(TAG, "response_truncated requestId=" + requestId + " chars=" + fullText.length());
                        }
                        finishDone(session, terminal, callback, requestId, fullText.toString());
                        return;
                    }
                } catch (JSONException parseError) {
                    Log.w(TAG, "Skipping unparsable SSE chunk requestId=" + requestId, parseError);
                }
            }

            if (!session.isCancelled() && !terminal.get()) {
                if (!sawSsePayload && nonSseResponse.length() > 0) {
                    parseNonStreamingResponse(requestId, nonSseResponse.toString(), callback, terminal, fullText, session);
                }
                if (!terminal.get()) {
                    if (fullText.length() == 0) {
                        finishError(session, terminal, callback, requestId, "empty_response", "AI 未返回可用内容，请重试");
                    } else {
                        finishDone(session, terminal, callback, requestId, fullText.toString());
                    }
                }
            }
        } catch (Exception e) {
            if (!session.isCancelled()) {
                finishError(session, terminal, callback, requestId, "request_failed",
                        e instanceof java.net.UnknownHostException ? "无法连接模型服务，请检查网络和服务地址"
                        : e instanceof java.net.SocketTimeoutException ? "模型服务响应超时，请稍后重试"
                        : e instanceof java.io.IOException ? "网络请求失败，请检查连接后重试"
                        : "AI 请求失败，请检查模型配置后重试");
                Log.e(TAG, "execute failed requestId=" + requestId, e);
            }
        } finally {
            if (connection != null) {
                connection.disconnect();
            }
        }
    }

    private void parseNonStreamingResponse(String requestId, String body, Callback callback,
            java.util.concurrent.atomic.AtomicBoolean terminal, StringBuilder fullText,
            AiRequestSession session) throws JSONException {
        if (session.isCancelled()) {
            return;
        }
        JSONObject response;
        try {
            response = new JSONObject(body);
        } catch (JSONException e) {
            finishError(session, terminal, callback, requestId, "invalid_response", "AI 返回内容无法解析，请重试");
            return;
        }
        JSONObject providerError = response.optJSONObject("error");
        if (providerError != null) {
            finishError(session, terminal, callback, requestId, "provider_error",
                    providerError.optString("message", "AI provider returned an error"));
            return;
        }
        JSONArray choices = response.optJSONArray("choices");
        JSONObject choice = choices != null && choices.length() > 0 ? choices.optJSONObject(0) : null;
        JSONObject message = choice == null ? null : choice.optJSONObject("message");
        Object raw = message != null ? message.opt("content") : choice == null ? null : choice.opt("text");
        String content = callback.sanitizePayload(requestId, raw, "done_payload");
        if (content.isEmpty()) {
            finishError(session, terminal, callback, requestId, "empty_response", "AI 未返回可用内容，请重试");
            return;
        }
        fullText.setLength(0);
        fullText.append(content);
        finishDone(session, terminal, callback, requestId, fullText.toString());
    }

    private void finishDone(AiRequestSession session, java.util.concurrent.atomic.AtomicBoolean terminal, Callback callback,
            String requestId, String text) throws JSONException {
        if (session.isCancelled()) {
            return;
        }
        String sanitized = callback.sanitizePayload(requestId, text, "done_payload");
        if (sanitized.isEmpty()) {
            finishError(session, terminal, callback, requestId, "empty_response", "AI 未返回可用内容，请重试");
        } else if (!session.isCancelled() && terminal.compareAndSet(false, true) && !session.isCancelled()) {
            callback.onDone(requestId, sanitized);
        }
    }

    private void finishError(AiRequestSession session, java.util.concurrent.atomic.AtomicBoolean terminal, Callback callback,
            String requestId, String code, String message) {
        if (!session.isCancelled() && terminal.compareAndSet(false, true) && !session.isCancelled()) {
            callback.onError(requestId, code, message == null || message.isEmpty() ? "AI request failed" : message);
        }
    }

    private String limitErrorText(String value) {
        String text = value == null ? "" : value.trim();
        return text.length() > 1000 ? text.substring(0, 1000) : text;
    }

    private String readStreamAsText(InputStream inputStream) {
        if (inputStream == null) {
            return "";
        }
        try {
            BufferedReader reader = new BufferedReader(new InputStreamReader(inputStream, StandardCharsets.UTF_8));
            StringBuilder builder = new StringBuilder();
            String line;
            while ((line = reader.readLine()) != null) {
                if (builder.length() > 0) {
                    builder.append('\n');
                }
                builder.append(line);
            }
            return builder.toString();
        } catch (IOException e) {
            return "";
        }
    }

    // Signed image URLs are separate requests. Never forward the model API key.
    private static String downloadGeneratedImage(String source, AiRequestSession session) throws IOException {
        final int limit = 16 * 1024 * 1024;
        HttpURLConnection download = null;
        try {
            URL url = new URL(source);
            if (!"https".equalsIgnoreCase(url.getProtocol()) || url.getUserInfo() != null
                    || url.getHost().isEmpty()) throw new IOException();
            download = (HttpURLConnection) url.openConnection();
            download.setInstanceFollowRedirects(false);
            download.setConnectTimeout(15000);
            download.setReadTimeout(30000);
            session.bindConnection(download);
            if (session.isCancelled()) return "";
            if (download.getResponseCode() != 200 || download.getContentLengthLong() > limit)
                throw new IOException();
            try (InputStream in = download.getInputStream();
                 ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[16384];
                int n;
                while ((n = in.read(buffer)) != -1) {
                    if (session.isCancelled()) return "";
                    if (bytes.size() + n > limit) throw new IOException();
                    bytes.write(buffer, 0, n);
                }
                byte[] data = bytes.toByteArray();
                android.graphics.BitmapFactory.Options bounds = new android.graphics.BitmapFactory.Options();
                bounds.inJustDecodeBounds = true;
                android.graphics.BitmapFactory.decodeByteArray(data, 0, data.length, bounds);
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0 ||
                        (long) bounds.outWidth * bounds.outHeight > 24000000L) throw new IOException();
                return android.util.Base64.encodeToString(data, android.util.Base64.NO_WRAP);
            }
        } catch (IOException failure) {
            throw new IOException("无法下载生成的图片，请检查图片链接、格式或大小");
        } finally {
            if (download != null) download.disconnect();
        }
    }

    /** 非流式图片生成请求（OpenAI images/generations 兼容）。返回 data[].b64_json 列表。 */
    public void executeImageGen(String endpoint, String apiKey, String model, String prompt,
            String size, int count, AiRequestSession session, ImageGenCallback callback) {
        HttpURLConnection connection = null;
        try {
            URL url = new URL(endpoint);
            connection = (HttpURLConnection) url.openConnection();
            session.bindConnection(connection);
            connection.setRequestMethod("POST");
            connection.setConnectTimeout(60000);
            connection.setReadTimeout(120000);
            connection.setDoOutput(true);
            connection.setRequestProperty("Content-Type", "application/json; charset=UTF-8");
            if (apiKey != null && !apiKey.trim().isEmpty()) {
                connection.setRequestProperty("Authorization", "Bearer " + apiKey.trim());
            }

            JSONObject body = new JSONObject();
            body.put("model", model);
            body.put("prompt", prompt);
            body.put("size", size);
            body.put("response_format", "b64_json");
            body.put("n", count);

            byte[] requestBody = body.toString().getBytes(StandardCharsets.UTF_8);
            connection.getOutputStream().write(requestBody);

            int statusCode = connection.getResponseCode();
            if (statusCode < 200 || statusCode >= 300) {
                String errorText = readStreamAsText(connection.getErrorStream());
                callback.onError("http_" + statusCode, errorText.isEmpty() ? "图片生成失败" : errorText);
                return;
            }

            String responseText = readStreamAsText(connection.getInputStream());
            if (session.isCancelled()) {
                return;
            }
            JSONObject response = new JSONObject(responseText);
            JSONArray dataArray = response.optJSONArray("data");
            if (dataArray == null || dataArray.length() == 0) {
                String errMsg = response.optString("err_message", "");
                callback.onError("empty_data", errMsg.isEmpty() ? "图片生成返回为空" : errMsg);
                return;
            }
            List<String> base64List = new ArrayList<>();
            for (int i = 0; i < dataArray.length(); i++) {
                if (session.isCancelled()) {
                    return;
                }
                JSONObject item = dataArray.optJSONObject(i);
                if (item == null) {
                    continue;
                }
                String b64 = item.isNull("b64_json") ? "" : item.optString("b64_json", "").trim();
                if (b64.isEmpty() && !item.isNull("url")) {
                    String source = item.optString("url", "").trim();
                    if (source.startsWith("data:image/")) {
                        b64 = source;
                    } else if (!source.isEmpty()) {
                        b64 = downloadGeneratedImage(source, session);
                    }
                }
                if (b64.startsWith("data:image/")) {
                    int marker = b64.indexOf(";base64,");
                    b64 = marker < 0 ? "" : b64.substring(marker + 8);
                }
                if (session.isCancelled()) return;
                if (!b64.isEmpty()) {
                    base64List.add(b64);
                }
            }
            if (base64List.isEmpty()) {
                callback.onError("no_image", "模型未返回可用的图片或图片链接");
                return;
            }
            callback.onImages(base64List);
        } catch (Exception e) {
            if (!session.isCancelled()) {
                callback.onError("image_gen_failed", e.getMessage() == null ? "图片生成失败" : e.getMessage());
                Log.e(TAG, "executeImageGen failed", e);
            }
        } finally {
            if (connection != null) {
                connection.disconnect();
            }
        }
    }
}
