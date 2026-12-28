package dev.clickapk.obbfixture;

import android.app.Activity;
import android.graphics.Color;
import android.os.Bundle;
import android.widget.TextView;
import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/** An offline, permission-free check of both expansion files after deployment. */
public final class MainActivity extends Activity {
    private String check(String kind, int revision, int repeats) {
        String name = kind + "." + revision + "." + getPackageName() + ".obb";
        File file = new File(getObbDir(), name);
        byte[] block = ("ClickAPK " + kind + "\n").getBytes(StandardCharsets.UTF_8);
        try (BufferedInputStream input = new BufferedInputStream(new FileInputStream(file))) {
            for (int i = 0; i < repeats; i++) {
                for (byte b : block) if (input.read() != (b & 255)) return "BAD";
            }
            return input.read() == -1 ? "OK" : "BAD";
        } catch (IOException ex) {
            return "MISSING";
        }
    }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        TextView view = new TextView(this);
        view.setTextSize(22);
        view.setGravity(android.view.Gravity.CENTER);
        view.setText("Checking expansion files…");
        setContentView(view);
        new Thread(() -> {
            String main = check("main", 37, 131072);
            String patch = check("patch", 42, 4096);
            boolean valid = "OK".equals(main) && "OK".equals(patch);
            runOnUiThread(() -> {
                view.setTextColor(Color.WHITE);
                view.setBackgroundColor(valid ? 0xFF11604D : 0xFF922F41);
                view.setText((valid ? "OBB PASS" : "OBB FAIL") +
                    "\n\nmain.37    " + main + "\npatch.42    " + patch);
            });
        }).start();
    }
}
