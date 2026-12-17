package dev.drawdo.app;

import android.app.NativeActivity;
import android.os.Bundle;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;

public final class MainActivity extends android.app.NativeActivity {
    static { System.loadLibrary("drawdo"); }
    private dev.drawdo.textbuffers.TextEditor editor;
    private static android.graphics.Typeface alternateFont;
    private static native void setInsets(int top, int bottom, int ime);
    @Override public void onCreate(android.os.Bundle state) {
        dev.drawdo.datafriend.IdentityStore.install(this);
        alternateFont=android.graphics.Typeface.createFromAsset(getAssets(),"Dekko-Regular.ttf");
        editor = new dev.drawdo.textbuffers.TextEditor(this);
        super.onCreate(state);
        receiveInvite(getIntent());
        new dev.drawdo.accessibleui.Accessibility(this);
        getWindow().setStatusBarColor(android.graphics.Color.WHITE);
        getWindow().setNavigationBarColor(android.graphics.Color.WHITE);
        getWindow().setSoftInputMode(android.view.WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING
            | android.view.WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN);
        android.view.View decor = getWindow().getDecorView();
        decor.setSystemUiVisibility(android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR |
            android.view.View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        android.view.View content = findViewById(android.R.id.content);
        content.setFocusableInTouchMode(true);
        content.requestFocus();
        decor.setOnApplyWindowInsetsListener((view, insets) -> {
            // Keyboard occlusion must not become a new app layout/safe area.
            if (android.os.Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets bars = insets.getInsetsIgnoringVisibility(
                    android.view.WindowInsets.Type.systemBars() | android.view.WindowInsets.Type.displayCutout());
                setInsets(bars.top, bars.bottom, insets.getInsets(android.view.WindowInsets.Type.ime()).bottom);
            } else {
                setInsets(insets.getStableInsetTop(), insets.getStableInsetBottom(), insets.getSystemWindowInsetBottom());
            }
            return insets;
        });
        decor.requestApplyInsets();
    }

    public void feedback(boolean selection) {
        runOnUiThread(() -> getWindow().getDecorView().performHapticFeedback(
            selection ? android.view.HapticFeedbackConstants.CLOCK_TICK
                      : android.view.HapticFeedbackConstants.LONG_PRESS));
    }
    public void showError(String message) {
        runOnUiThread(() -> new android.app.AlertDialog.Builder(this)
            .setTitle("iCare Native").setMessage(message).setPositiveButton("OK", null).show());
    }
    @Override public void onWindowFocusChanged(boolean focused) {
        // The editor's window belongs to this foreground app. Keep Sokol's
        // frame/network loop running through that focus handoff; onPause still
        // suspends it when the activity actually leaves the foreground.
        super.onWindowFocusChanged(focused || (editor != null && editor.hasWindow()));
    }
    @Override protected void onPause() { editor.pause(); super.onPause(); }
    /** Called only when a cached label changes, never once per glyph per frame. */
    public static Bitmap rasterText(byte[] utf8, float pixels, int maxWidth, int maxHeight, boolean alternate,
                                    float ratio, int[] metrics) {
        String text = new String(utf8, java.nio.charset.StandardCharsets.UTF_8);
        TextPaint paint = new TextPaint(Paint.ANTI_ALIAS_FLAG | Paint.SUBPIXEL_TEXT_FLAG);
        if(alternate)paint.setTypeface(alternateFont);
        paint.setTextSize(pixels);
        boolean color = false;
        for (byte b : utf8) {
            if (b < 0) {
                color = true;
                break;
            }
        }
        Bitmap.Config format = color ? Bitmap.Config.ARGB_8888 : Bitmap.Config.ALPHA_8;
        paint.setColor(color ? Color.MAGENTA : Color.WHITE);
        if (maxHeight > 0) {
            // These metrics match the multiline editor, including font padding
            // and wrapping. Only the visible viewport gets a bitmap.
            if (!alternate) paint.setTypeface(android.graphics.Typeface.DEFAULT);
            int width = Math.max(1, maxWidth);
            StaticLayout layout = StaticLayout.Builder.obtain(text, 0, text.length(), paint, width)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(false)
                .setLineSpacing(0, 1).setBreakStrategy(Layout.BREAK_STRATEGY_SIMPLE)
                .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE)
                .setTextDirection(android.text.TextDirectionHeuristics.FIRSTSTRONG_LTR).build();
            return drawText(layout, width, Math.min(maxHeight, layout.getHeight()), format, ratio, metrics);
        }
        if (maxWidth > 0) text = android.text.TextUtils.ellipsize(text, paint, maxWidth - 4, android.text.TextUtils.TruncateAt.END).toString();
        int width = Math.max(1, (int)Math.ceil(Layout.getDesiredWidth(text, paint)) + 4);
        StaticLayout layout = StaticLayout.Builder.obtain(text, 0, text.length(), paint, width)
            .setAlignment(Layout.Alignment.ALIGN_NORMAL).setIncludePad(true).build();
        return drawText(layout, width, layout.getHeight(), format, ratio, metrics);
    }
    private static Bitmap drawText(StaticLayout layout, int width, int height, Bitmap.Config format,
                                   float ratio, int[] metrics) {
        height = Math.max(1, height);
        int w = (int)Math.ceil(width * (double)ratio);
        int h = (int)Math.ceil(height * (double)ratio);
        Bitmap image = Bitmap.createBitmap(w, h, format);
        Canvas canvas = new Canvas(image);
        if (metrics != null) {
            metrics[0] = width;
            metrics[1] = height;
            canvas.scale((float)w / width, (float)h / height);
        }
        layout.draw(canvas);
        return image;
    }
    private static native void inviteEvent(int kind, String id, byte[] value);

    private void receiveInvite(android.content.Intent intent) {
        android.net.Uri url = intent.getData();
        if (url != null && "icare-native".equals(url.getScheme()) && "invite".equals(url.getHost()))
            inviteEvent(3, url.getLastPathSegment(), null);
    }
    @Override protected void onNewIntent(android.content.Intent intent) {
        super.onNewIntent(intent);
        receiveInvite(intent);
    }
    public void invite(String url,byte[] body,String signature,boolean copy) {
        if (body == null) {
            runOnUiThread(() -> {
                if (copy) {
                    android.content.ClipboardManager manager = getSystemService(android.content.ClipboardManager.class);
                    manager.setPrimaryClip(android.content.ClipData.newPlainText("Invitation",url));
                } else {
                    android.content.Intent share = new android.content.Intent(android.content.Intent.ACTION_SEND);
                    share.setType("text/plain").putExtra(android.content.Intent.EXTRA_TEXT, url);
                    startActivity(android.content.Intent.createChooser(share, "Invite a friend"));
                }
            });
            return;
        }
        new Thread(() -> {
            javax.net.ssl.HttpsURLConnection c=null;
            try {
                c=(javax.net.ssl.HttpsURLConnection)new java.net.URL(url).openConnection();
                c.setInstanceFollowRedirects(false);
                c.setConnectTimeout(8000);
                c.setReadTimeout(10000);
                c.setRequestMethod("POST");
                c.setRequestProperty("X-Handshake-Signature",signature);
                c.setRequestProperty("Content-Type","application/json");
                c.setDoOutput(true);
                try(java.io.OutputStream out=c.getOutputStream()){out.write(body);}
                if(c.getResponseCode()/100!=2)throw new java.io.IOException();
                java.io.ByteArrayOutputStream data=new java.io.ByteArrayOutputStream();
                try(java.io.InputStream in=c.getInputStream()){
                    byte[] buf=new byte[8192];
                    for(int n;(n=in.read(buf))>0;){
                        if(data.size()+n>2097152)throw new java.io.IOException();
                        data.write(buf,0,n);
                    }
                }
                org.json.JSONObject result=new org.json.JSONObject(data.toString("UTF-8"));
                org.json.JSONArray rows=result.optJSONArray("relationships");
                if(rows==null)rows=new org.json.JSONArray().put(result);
                for(int i=0;i<rows.length();i++){
                    org.json.JSONObject row=rows.optJSONObject(i);
                    if(row!=null && "active".equals(row.optString("status")))
                        inviteEvent(2,row.optString("peer"),row.optString("peer_introduction").getBytes("UTF-8"));
                }
                inviteEvent(1,result.optString("id"),result.optString("url").getBytes("UTF-8"));
            } catch(Exception ex) {
                inviteEvent(0,null,null);
            } finally {
                if(c!=null)c.disconnect();
            }
        },"Invitations").start();
    }
}
