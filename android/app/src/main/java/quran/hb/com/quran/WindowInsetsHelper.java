package quran.hb.com.quran;

import android.app.Activity;
import android.os.Build;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import androidx.core.graphics.Insets;
import androidx.core.view.DisplayCutoutCompat;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;

public class WindowInsetsHelper {

    /**
     * Confines the activity strictly between display cutouts (e.g. camera punch-hole)
     * and the system navigation bar on ALL edges (bottom in portrait, left/right in landscape),
     * while hiding only the status bar and keeping the navigation bar visible so the OS
     * rotation-suggestion icon works normally.
     */
    public static void applySystemWindowInsets(final Activity activity) {
        if (activity == null) return;
        final Window window = activity.getWindow();
        if (window == null) return;

        // Avoid legacy FLAG_FULLSCREEN which can suppress the OS navigation-bar rotation button
        window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                WindowManager.LayoutParams lp = window.getAttributes();
                lp.layoutInDisplayCutoutMode =
                        WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
                window.setAttributes(lp);
            } catch (Exception ignored) {}
        }

        // Draw edge-to-edge and manage padding explicitly via WindowInsets
        WindowCompat.setDecorFitsSystemWindows(window, false);

        // Hide status bar while keeping navigation bar visible with default system behavior
        WindowInsetsControllerCompat controller =
                WindowCompat.getInsetsController(window, window.getDecorView());
        if (controller != null) {
            controller.setSystemBarsBehavior(WindowInsetsControllerCompat.BEHAVIOR_DEFAULT);
            controller.hide(WindowInsetsCompat.Type.statusBars());
            controller.show(WindowInsetsCompat.Type.navigationBars());
        }

        final View content = window.getDecorView().findViewById(android.R.id.content);
        if (content != null) {
            ViewCompat.setOnApplyWindowInsetsListener(content, new androidx.core.view.OnApplyWindowInsetsListener() {
                @Override
                public WindowInsetsCompat onApplyWindowInsets(View v, WindowInsetsCompat insets) {
                    DisplayCutoutCompat cutout = insets.getDisplayCutout();
                    Insets cutoutInsets = insets.getInsets(WindowInsetsCompat.Type.displayCutout());
                    Insets navInsets = insets.getInsets(WindowInsetsCompat.Type.navigationBars());

                    int top = (cutout != null) ? cutout.getSafeInsetTop() : 0;
                    if (top == 0) top = cutoutInsets.top;

                    int cutoutLeft = (cutout != null) ? cutout.getSafeInsetLeft() : cutoutInsets.left;
                    int cutoutRight = (cutout != null) ? cutout.getSafeInsetRight() : cutoutInsets.right;
                    int cutoutBottom = (cutout != null) ? cutout.getSafeInsetBottom() : cutoutInsets.bottom;

                    // Account for navigation bar on bottom (portrait) AND left/right (landscape)
                    int left = Math.max(cutoutLeft, navInsets.left);
                    int right = Math.max(cutoutRight, navInsets.right);
                    int bottom = Math.max(cutoutBottom, navInsets.bottom);

                    v.setPadding(left, top, right, bottom);
                    return insets;
                }
            });
            ViewCompat.requestApplyInsets(content);
        }
    }
}
