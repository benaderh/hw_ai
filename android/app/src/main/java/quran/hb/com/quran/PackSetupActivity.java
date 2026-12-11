package quran.hb.com.quran;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/**
 * Direct, resumable offline pack downloader.
 * - First launch: automatically downloads Hafs Mushaf + timings (~52 MB).
 * - On-demand launch (EXTRA_REQUESTED_PACK): downloads only the requested pack
 *   (wi, fonts, ha_audio, wa_audio, or asr_onnx) and returns to the caller.
 * - Supports HTTP Range resume (.part files), parallel downloads (2 workers),
 *   automatic retries, and buffered ZIP extraction.
 */
public class PackSetupActivity extends Activity {

    public static final String EXTRA_REQUESTED_PACK = "requested_pack";
    public static final String EXTRA_RETURN_TO_CALLER = "return_to_caller";

    public static final String BASE_PACK_URL =
            "https://github.com/benaderh/Iqra/releases/download/packs-v1/";
    public static final String ASR_MODEL_URL =
            "https://huggingface.co/Tidzo/darten-zipformer-quran/resolve/main/zipformer_p_arabic_v3.int8.onnx";
    public static final String ASR_MODEL_FILE_NAME =
            "v2_zipformer_zipformer_p_arabic_v3.int8.onnx";

    private static final int MAX_RETRIES = 3;
    private static final int PARALLEL_DOWNLOADS = 2;
    private static final int BUFFER_SIZE = 65536;

    private TextView titleView;
    private TextView statusView;
    private TextView detailView;
    private ProgressBar progressBar;
    private Button primaryBtn;
    private Button cancelBtn;

    private final Object mkdirLock = new Object();
    private volatile boolean isRunning = false;
    private volatile boolean isCancelled = false;
    private boolean launchedMain = false;
    private String requestedPackId = null;
    private boolean returnToCaller = false;

    private static class PackItem {
        final String id;
        final String labelAr;
        final String url;
        final String fileName;
        final boolean isZip;
        final long estimatedBytes;

        PackItem(
                String id,
                String labelAr,
                String url,
                String fileName,
                boolean isZip,
                double estimatedMb) {
            this.id = id;
            this.labelAr = labelAr;
            this.url = url;
            this.fileName = fileName;
            this.isZip = isZip;
            this.estimatedBytes = Math.round(estimatedMb * 1048576.0);
        }
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        if (getIntent() != null) {
            requestedPackId = getIntent().getStringExtra(EXTRA_REQUESTED_PACK);
            returnToCaller = getIntent().getBooleanExtra(EXTRA_RETURN_TO_CALLER, false);
        }

        buildUi();
        WindowInsetsHelper.applySystemWindowInsets(this);

        List<PackItem> queue = buildInitialQueue();
        if (queue.isEmpty()) {
            finishSuccess();
            return;
        }

        startInstallQueue(queue);
    }

    private void buildUi() {
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER);
        root.setBackgroundColor(Color.parseColor("#0F1715"));
        int pad = dp(24);
        root.setPadding(pad, pad, pad, pad);

        titleView = new TextView(this);
        titleView.setText(resolveScreenTitle());
        titleView.setTextColor(Color.WHITE);
        titleView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 21);
        titleView.setTypeface(null, Typeface.BOLD);
        titleView.setGravity(Gravity.CENTER);
        root.addView(titleView);

        statusView = new TextView(this);
        statusView.setText("جاري تحضير التحميل...");
        statusView.setTextColor(Color.parseColor("#A7F3D0"));
        statusView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        statusView.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams lpStatus = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lpStatus.topMargin = dp(16);
        root.addView(statusView, lpStatus);

        progressBar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progressBar.setMax(1000);
        progressBar.setProgress(0);
        LinearLayout.LayoutParams lpBar = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(10));
        lpBar.topMargin = dp(20);
        root.addView(progressBar, lpBar);

        detailView = new TextView(this);
        detailView.setText("");
        detailView.setTextColor(Color.parseColor("#D1D5DB"));
        detailView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        detailView.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams lpDetail = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lpDetail.topMargin = dp(10);
        root.addView(detailView, lpDetail);

        primaryBtn = new Button(this);
        primaryBtn.setText("إعادة المحاولة");
        primaryBtn.setTextColor(Color.WHITE);
        primaryBtn.setBackgroundColor(Color.parseColor("#10B981"));
        primaryBtn.setVisibility(View.GONE);
        primaryBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                List<PackItem> queue = buildInitialQueue();
                if (queue.isEmpty()) {
                    finishSuccess();
                    return;
                }
                startInstallQueue(queue);
            }
        });
        LinearLayout.LayoutParams lpPrimary = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lpPrimary.topMargin = dp(24);
        root.addView(primaryBtn, lpPrimary);

        cancelBtn = new Button(this);
        cancelBtn.setText("إلغاء والعودة للمصحف");
        cancelBtn.setTextColor(Color.parseColor("#E5E7EB"));
        cancelBtn.setBackgroundColor(Color.parseColor("#1F2937"));
        cancelBtn.setVisibility((returnToCaller || QuranStorage.hasEssentialPacks(this))
                ? View.VISIBLE : View.GONE);
        cancelBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                isCancelled = true;
                setResult(RESULT_CANCELED);
                finish();
            }
        });
        LinearLayout.LayoutParams lpCancel = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lpCancel.topMargin = dp(12);
        root.addView(cancelBtn, lpCancel);

        setContentView(root);
    }

    private String resolveScreenTitle() {
        if ("wi".equals(requestedPackId)) return "تحميل مصحف ورش";
        if ("hi".equals(requestedPackId)) return "تحميل مصحف حفص";
        if ("ha_audio".equals(requestedPackId)) return "تحميل تلاوة حفص";
        if ("wa_audio".equals(requestedPackId)) return "تحميل تلاوة ورش";
        if ("fonts".equals(requestedPackId)) return "تحميل خطوط المصحف والتفسير";
        if ("asr_onnx".equals(requestedPackId)) return "تحميل نموذج التلاوة الذكي";
        return "تحميل مصحف حفص";
    }

    private List<PackItem> buildInitialQueue() {
        if (requestedPackId != null && !requestedPackId.isEmpty()) {
            return buildQueueForRequestedPack(requestedPackId);
        }
        // Default first-launch mode: Hafs Mushaf only (~52 MB)
        List<PackItem> queue = new ArrayList<PackItem>();
        if (!QuranStorage.hasPackXls(this)) {
            queue.add(createXlsPack());
        }
        if (!QuranStorage.hasPackHI(this)) {
            queue.add(createHiPack());
        }
        return queue;
    }

    private List<PackItem> buildQueueForRequestedPack(String packId) {
        List<PackItem> queue = new ArrayList<PackItem>();
        if (!QuranStorage.hasPackXls(this)) {
            queue.add(createXlsPack());
        }
        if ("hi".equals(packId) && !QuranStorage.hasPackHI(this)) {
            queue.add(createHiPack());
        } else if ("wi".equals(packId) && !QuranStorage.hasPackWI(this)) {
            queue.add(createWiPack());
        } else if ("ha_audio".equals(packId) && !QuranStorage.hasPackAudioHA(this)) {
            queue.add(createHaAudioPack());
        } else if ("wa_audio".equals(packId) && !QuranStorage.hasPackAudioWA(this)) {
            queue.add(createWaAudioPack());
        } else if ("fonts".equals(packId) && !QuranStorage.hasPackFonts(this)) {
            queue.add(createFontsPack());
        } else if ("asr_onnx".equals(packId) && !QuranStorage.hasAsrModel(this)) {
            queue.add(createAsrPack());
        }
        return queue;
    }

    private PackItem createXlsPack() {
        return new PackItem("xls", "مواقيت التلاوة (.xls)", BASE_PACK_URL + "pack_xls.zip", "pack_xls.zip", true, 2.22);
    }

    private PackItem createHiPack() {
        return new PackItem("hi", "صفحات مصحف حفص", BASE_PACK_URL + "pack_hi.zip", "pack_hi.zip", true, 50.12);
    }

    private PackItem createWiPack() {
        return new PackItem("wi", "صفحات مصحف ورش", BASE_PACK_URL + "pack_wi.zip", "pack_wi.zip", true, 80.85);
    }

    private PackItem createFontsPack() {
        return new PackItem("fonts", "خطوط المصحف والتفسير", BASE_PACK_URL + "pack_fonts.zip", "pack_fonts.zip", true, 49.07);
    }

    private PackItem createHaAudioPack() {
        return new PackItem("ha_audio", "تلاوة حفص (بدون إنترنت)", BASE_PACK_URL + "pack_ha_audio.zip", "pack_ha_audio.zip", true, 194.97);
    }

    private PackItem createWaAudioPack() {
        return new PackItem("wa_audio", "تلاوة ورش (بدون إنترنت)", BASE_PACK_URL + "pack_wa_audio.zip", "pack_wa_audio.zip", true, 114.48);
    }

    private PackItem createAsrPack() {
        return new PackItem("asr_onnx", "نموذج التلاوة الذكي", ASR_MODEL_URL, ASR_MODEL_FILE_NAME, false, 69.34);
    }

    private void startInstallQueue(final List<PackItem> queue) {
        if (isRunning || queue.isEmpty()) return;
        isRunning = true;
        isCancelled = false;
        primaryBtn.setVisibility(View.GONE);
        progressBar.setIndeterminate(false);
        progressBar.setProgress(0);
        statusView.setText(queue.size() == 1
                ? "جاري تحميل: " + queue.get(0).labelAr
                : "جاري تحميل البيانات...");
        detailView.setText("جاري الاتصال بالخادم...");

        new Thread(new Runnable() {
            @Override
            public void run() {
                final File rootDir = QuranStorage.getInternalRoot(PackSetupActivity.this);
                if (!rootDir.exists()) rootDir.mkdirs();

                final int totalItems = queue.size();
                final AtomicLong[] receivedPerItem = new AtomicLong[totalItems];
                final AtomicLong[] totalPerItem = new AtomicLong[totalItems];
                for (int i = 0; i < totalItems; i++) {
                    File existingPart = new File(getCacheDir(), queue.get(i).fileName + ".part");
                    long partLen = existingPart.exists() ? existingPart.length() : 0L;
                    receivedPerItem[i] = new AtomicLong(partLen);
                    totalPerItem[i] = new AtomicLong(Math.max(queue.get(i).estimatedBytes, partLen));
                }

                final AtomicInteger completedCount = new AtomicInteger(0);
                final AtomicBoolean anyFailed = new AtomicBoolean(false);
                final String[] failedLabel = new String[1];
                final long startTimeMs = System.currentTimeMillis();
                final AtomicLong initialBytes = new AtomicLong(0L);
                for (AtomicLong r : receivedPerItem) {
                    initialBytes.addAndGet(r.get());
                }

                final AtomicBoolean tickerRunning = new AtomicBoolean(true);
                Thread ticker = new Thread(new Runnable() {
                    @Override
                    public void run() {
                        while (tickerRunning.get() && !isCancelled) {
                            long sumReceived = 0L;
                            long sumTotal = 0L;
                            for (int i = 0; i < totalItems; i++) {
                                sumReceived += receivedPerItem[i].get();
                                sumTotal += Math.max(totalPerItem[i].get(), receivedPerItem[i].get());
                            }
                            final long r = sumReceived;
                            final long t = sumTotal;
                            long elapsedMs = Math.max(1L, System.currentTimeMillis() - startTimeMs);
                            long deltaBytes = Math.max(0L, r - initialBytes.get());
                            final double mbPerSec = (deltaBytes / 1048576.0) / (elapsedMs / 1000.0);
                            final int done = completedCount.get();

                            runOnUiThread(new Runnable() {
                                @Override
                                public void run() {
                                    if (t > 0) {
                                        int permille = (int) Math.min(1000L, (r * 1000L) / t);
                                        progressBar.setProgress(permille);
                                        if (totalItems > 1) {
                                            detailView.setText(String.format(
                                                    Locale.US,
                                                    "%d%%  (%d/%d)",
                                                    permille / 10,
                                                    done,
                                                    totalItems));
                                        } else {
                                            detailView.setText(String.format(
                                                    Locale.US,
                                                    "%d%%",
                                                    permille / 10));
                                        }
                                    }
                                }
                            });

                            try {
                                Thread.sleep(250);
                            } catch (InterruptedException ignored) {
                                break;
                            }
                        }
                    }
                });
                ticker.start();

                int threads = Math.min(PARALLEL_DOWNLOADS, totalItems);
                ExecutorService pool = Executors.newFixedThreadPool(threads);
                List<Future<Boolean>> futures = new ArrayList<Future<Boolean>>();
                for (int i = 0; i < totalItems; i++) {
                    final int idx = i;
                    final PackItem item = queue.get(i);
                    futures.add(pool.submit(new Callable<Boolean>() {
                        @Override
                        public Boolean call() {
                            if (isCancelled) return false;
                            boolean ok = downloadAndExtractWithResume(
                                    rootDir, item, receivedPerItem[idx], totalPerItem[idx]);
                            if (ok) {
                                completedCount.incrementAndGet();
                            } else if (!isCancelled) {
                                anyFailed.set(true);
                                failedLabel[0] = item.labelAr;
                            }
                            return ok;
                        }
                    }));
                }

                pool.shutdown();
                for (Future<Boolean> f : futures) {
                    try {
                        f.get();
                    } catch (Exception e) {
                        anyFailed.set(true);
                    }
                }

                tickerRunning.set(false);
                try { ticker.join(500); } catch (InterruptedException ignored) {}

                isRunning = false;
                final boolean failed = anyFailed.get();
                final String errName = failedLabel[0];

                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (isCancelled) return;
                        if (failed) {
                            statusView.setText("تعذر إكمال التحميل: " + (errName != null ? errName : "حزمة"));
                            detailView.setText("تم حفظ التقدم. اضغط إعادة المحاولة لاستكمال التحميل.");
                            primaryBtn.setText("استكمال التحميل");
                            primaryBtn.setVisibility(View.VISIBLE);
                            return;
                        }
                        progressBar.setProgress(1000);
                        finishSuccess();
                    }
                });
            }
        }).start();
    }

    private boolean downloadAndExtractWithResume(
            File rootDir,
            PackItem item,
            AtomicLong receivedCounter,
            AtomicLong totalCounter) {

        File partFile = new File(getCacheDir(), item.fileName + ".part");

        for (int attempt = 1; attempt <= MAX_RETRIES; attempt++) {
            if (isCancelled) return false;
            HttpURLConnection conn = null;
            InputStream in = null;
            FileOutputStream out = null;

            try {
                long existingBytes = partFile.exists() ? partFile.length() : 0L;
                conn = openWithRedirects(item.url, existingBytes, 5);
                int code = conn.getResponseCode();

                if (code == 416) {
                    long remoteTotal = parseTotalFromContentRange(conn.getHeaderField("Content-Range"));
                    conn.disconnect();
                    conn = null;
                    if (remoteTotal > 0 && existingBytes == remoteTotal) {
                        totalCounter.set(remoteTotal);
                        receivedCounter.set(remoteTotal);
                        installDownloadedFile(partFile, rootDir, item);
                        return true;
                    }
                    if (partFile.exists()) partFile.delete();
                    receivedCounter.set(0L);
                    continue;
                }

                if (code != HttpURLConnection.HTTP_OK && code != HttpURLConnection.HTTP_PARTIAL) {
                    throw new IOException("HTTP status " + code + " for " + item.fileName);
                }

                boolean append = (code == HttpURLConnection.HTTP_PARTIAL && existingBytes > 0);
                if (!append && existingBytes > 0) {
                    if (partFile.exists()) partFile.delete();
                    existingBytes = 0L;
                }

                long contentLength = conn.getContentLengthLong();
                long totalBytes = -1L;
                if (append) {
                    long rangeTotal = parseTotalFromContentRange(conn.getHeaderField("Content-Range"));
                    if (rangeTotal > 0) {
                        totalBytes = rangeTotal;
                    } else if (contentLength > 0) {
                        totalBytes = existingBytes + contentLength;
                    }
                } else if (contentLength > 0) {
                    totalBytes = contentLength;
                }

                if (totalBytes > 0) {
                    totalCounter.set(totalBytes);
                }
                receivedCounter.set(existingBytes);

                in = new BufferedInputStream(conn.getInputStream(), BUFFER_SIZE);
                out = new FileOutputStream(partFile, append);

                byte[] buf = new byte[BUFFER_SIZE];
                long received = existingBytes;
                int read;
                while ((read = in.read(buf)) != -1) {
                    if (isCancelled) return false;
                    out.write(buf, 0, read);
                    received += read;
                    receivedCounter.set(received);
                }
                out.flush();
                out.close();
                out = null;
                in.close();
                in = null;
                conn.disconnect();
                conn = null;

                if (totalBytes > 0 && received < totalBytes) {
                    throw new IOException("Incomplete download: " + received + " / " + totalBytes);
                }

                installDownloadedFile(partFile, rootDir, item);
                return true;
            } catch (Exception e) {
                e.printStackTrace();
                if (attempt < MAX_RETRIES && !isCancelled) {
                    try {
                        Thread.sleep(1500L * attempt);
                    } catch (InterruptedException ignored) {
                        return false;
                    }
                }
            } finally {
                try { if (out != null) out.close(); } catch (Exception ignored) {}
                try { if (in != null) in.close(); } catch (Exception ignored) {}
                if (conn != null) conn.disconnect();
            }
        }
        return false;
    }

    private void installDownloadedFile(File partFile, File rootDir, PackItem item) throws IOException {
        if (item.isZip) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    statusView.setText("جاري فك ضغط: " + item.labelAr);
                }
            });
            extractZipSafely(partFile, rootDir);
            if (partFile.exists()) partFile.delete();
        } else {
            File targetModel = new File(getFilesDir(), item.fileName);
            if (targetModel.exists()) targetModel.delete();
            if (!partFile.renameTo(targetModel)) {
                copyRawFile(partFile, targetModel);
                if (partFile.exists()) partFile.delete();
            }
        }
    }

    private long parseTotalFromContentRange(String contentRange) {
        if (contentRange == null) return -1L;
        int slash = contentRange.lastIndexOf('/');
        if (slash < 0 || slash + 1 >= contentRange.length()) return -1L;
        String totalPart = contentRange.substring(slash + 1).trim();
        if ("*".equals(totalPart)) return -1L;
        try {
            return Long.parseLong(totalPart);
        } catch (NumberFormatException e) {
            return -1L;
        }
    }

    private void copyRawFile(File src, File dst) throws IOException {
        InputStream in = new BufferedInputStream(new FileInputStream(src), BUFFER_SIZE);
        BufferedOutputStream out = new BufferedOutputStream(new FileOutputStream(dst), BUFFER_SIZE);
        try {
            byte[] buf = new byte[BUFFER_SIZE];
            int n;
            while ((n = in.read(buf)) != -1) {
                out.write(buf, 0, n);
            }
            out.flush();
        } finally {
            try { out.close(); } catch (Exception ignored) {}
            try { in.close(); } catch (Exception ignored) {}
        }
    }

    private HttpURLConnection openWithRedirects(String urlStr, long rangeStart, int maxRedirects) throws IOException {
        String current = urlStr;
        for (int i = 0; i <= maxRedirects; i++) {
            HttpURLConnection conn = (HttpURLConnection) new URL(current).openConnection();
            conn.setInstanceFollowRedirects(false);
            conn.setConnectTimeout(15000);
            conn.setReadTimeout(30000);
            conn.setRequestProperty("User-Agent", "Iqra-Android/1.0");
            if (rangeStart > 0) {
                conn.setRequestProperty("Range", "bytes=" + rangeStart + "-");
            }
            int code = conn.getResponseCode();
            if (code == HttpURLConnection.HTTP_MOVED_PERM
                    || code == HttpURLConnection.HTTP_MOVED_TEMP
                    || code == HttpURLConnection.HTTP_SEE_OTHER
                    || code == 307
                    || code == 308) {
                String location = conn.getHeaderField("Location");
                conn.disconnect();
                if (location == null || location.isEmpty()) {
                    throw new IOException("Empty redirect location");
                }
                current = new URL(new URL(current), location).toString();
                continue;
            }
            return conn;
        }
        throw new IOException("Too many redirects");
    }

    private void extractZipSafely(File zipFile, File targetRoot) throws IOException {
        FileInputStream fis = new FileInputStream(zipFile);
        try {
            extractZipStreamSafely(fis, targetRoot);
        } finally {
            fis.close();
        }
    }

    private void extractZipStreamSafely(InputStream rawStream, File targetRoot) throws IOException {
        String canonicalRoot = targetRoot.getCanonicalPath() + File.separator;
        ZipInputStream zis = null;
        try {
            zis = new ZipInputStream(new BufferedInputStream(rawStream, BUFFER_SIZE));
            byte[] buf = new byte[BUFFER_SIZE];
            ZipEntry entry;
            while ((entry = zis.getNextEntry()) != null) {
                if (isCancelled) {
                    throw new IOException("Extraction cancelled");
                }
                String relName = entry.getName().replace('\\', '/');
                if (relName.startsWith("QuranHW/")) {
                    relName = relName.substring("QuranHW/".length());
                } else if ("QuranHW".equals(relName)) {
                    zis.closeEntry();
                    continue;
                }
                if (relName.isEmpty()) {
                    zis.closeEntry();
                    continue;
                }
                File outFile = new File(targetRoot, relName);
                String canonicalOut = outFile.getCanonicalPath();
                if (!canonicalOut.startsWith(canonicalRoot)) {
                    throw new SecurityException("Blocked unsafe zip entry: " + entry.getName());
                }
                if (entry.isDirectory()) {
                    synchronized (mkdirLock) {
                        if (!outFile.exists()) outFile.mkdirs();
                    }
                } else {
                    File parent = outFile.getParentFile();
                    if (parent != null) {
                        synchronized (mkdirLock) {
                            if (!parent.exists()) parent.mkdirs();
                        }
                    }
                    BufferedOutputStream fos = new BufferedOutputStream(new FileOutputStream(outFile), BUFFER_SIZE);
                    try {
                        int count;
                        while ((count = zis.read(buf)) != -1) {
                            fos.write(buf, 0, count);
                        }
                        fos.flush();
                    } finally {
                        fos.close();
                    }
                }
                zis.closeEntry();
            }
        } finally {
            if (zis != null) zis.close();
        }
    }

    private void finishSuccess() {
        if (returnToCaller) {
            setResult(RESULT_OK);
            finish();
        } else {
            launchQMain();
        }
    }

    private void launchQMain() {
        if (launchedMain || isFinishing()) return;
        launchedMain = true;
        Intent intent = new Intent(this, QMain.class);
        intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        startActivity(intent);
        finish();
    }

    private int dp(int value) {
        return Math.round(TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, value, getResources().getDisplayMetrics()));
    }

    @Override
    protected void onDestroy() {
        isCancelled = true;
        super.onDestroy();
    }
}
