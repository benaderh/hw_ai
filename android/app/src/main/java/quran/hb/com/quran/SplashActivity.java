package quran.hb.com.quran;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;

public class SplashActivity extends Activity {

    private static final int REQUEST_LEGACY_STORAGE = 1;
    private boolean hasLaunched = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        // On Android < 11, request legacy read permission only if an external QuranHW folder already exists
        // and internal packs are not yet installed.
        if (Build.VERSION.SDK_INT >= 23 && Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            if (!QuranStorage.hasEssentialPacks(this)
                    && QuranStorage.getExternalRoot().exists()
                    && checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE)
                            != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(new String[]{
                        android.Manifest.permission.READ_EXTERNAL_STORAGE
                }, REQUEST_LEGACY_STORAGE);
                return;
            }
        }

        routeNext();
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQUEST_LEGACY_STORAGE) {
            routeNext();
        }
    }

    private void routeNext() {
        if (hasLaunched || isFinishing()) return;
        hasLaunched = true;

        if (QuranStorage.hasEssentialPacks(this)) {
            startActivity(new Intent(this, QMain.class));
        } else {
            startActivity(new Intent(this, PackSetupActivity.class));
        }
        finish();
    }
}
