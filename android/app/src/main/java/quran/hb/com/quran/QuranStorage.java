package quran.hb.com.quran;

import android.content.Context;
import android.os.Build;
import android.os.Environment;

import java.io.File;
import java.util.ArrayList;

/**
 * Centralizes resolution of QuranHW data directories and files across:
 * 1) App-private internal storage: <filesDir>/QuranHW (requires zero storage permissions)
 * 2) Legacy external storage: /storage/emulated/0/QuranHW (backward compatibility)
 */
public final class QuranStorage {

    public static final String FOLDER_NAME = "QuranHW";
    private static final String[] IMAGE_EXTS = {".webp", ".jpg", ".jpeg", ".png"};
    private static final String[] AUDIO_EXTS = {".wav", ".mp3", ".m4a", ".ogg", ".opus"};

    private QuranStorage() {}

    /** App-private QuranHW root (no runtime storage permission required). */
    public static File getInternalRoot(Context context) {
        return new File(context.getFilesDir(), FOLDER_NAME);
    }

    /** Legacy external QuranHW root on /storage/emulated/0/QuranHW. */
    public static File getExternalRoot() {
        return new File(Environment.getExternalStorageDirectory(), FOLDER_NAME);
    }

    public static boolean canReadExternalStorage(Context context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return false;
        }
        return Build.VERSION.SDK_INT < 23
                || context.checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE)
                        == android.content.pm.PackageManager.PERMISSION_GRANTED;
    }

    /**
     * Returns the active root directory: prefers internal if populated,
     * falls back to readable external QuranHW if present, otherwise internal.
     */
    public static File getPreferredRoot(Context context) {
        File internal = getInternalRoot(context);
        if (hasImagePages(new File(internal, "HI")) || hasImagePages(new File(internal, "WI"))) {
            return internal;
        }
        if (canReadExternalStorage(context)) {
            File ext = getExternalRoot();
            if (ext.exists() && (hasImagePages(new File(ext, "HI")) || hasImagePages(new File(ext, "WI")))) {
                return ext;
            }
        }
        return internal;
    }

    /**
     * Searches internal then readable external root for a specific subdirectory.
     */
    public static File resolveSubDir(Context context, String subDirName) {
        File internalSub = new File(getInternalRoot(context), subDirName);
        if (internalSub.exists() && internalSub.isDirectory()) {
            String[] list = internalSub.list();
            if (list != null && list.length > 0) {
                return internalSub;
            }
        }
        if (canReadExternalStorage(context)) {
            File extSub = new File(getExternalRoot(), subDirName);
            if (extSub.exists() && extSub.isDirectory()) {
                return extSub;
            }
        }
        return internalSub;
    }

    /**
     * Finds a Mushaf page image (supports .webp, .jpg, .jpeg, .png).
     * Checks internal QuranHW/<subDir> first, then external QuranHW/<subDir>.
     */
    public static File findPageImage(Context context, String subDirName, int pageNum) {
        String baseName = "p" + pageNum;
        File[] dirs = candidateSubDirs(context, subDirName);
        for (File dir : dirs) {
            if (dir == null || !dir.exists()) continue;
            for (String ext : IMAGE_EXTS) {
                File f = new File(dir, baseName + ext);
                if (f.exists() && f.length() > 0) {
                    return f;
                }
            }
        }
        return null;
    }

    /**
     * Builds the ordered 609-page list [p608, p607, ..., p0] expected by QMain's ViewPager.
     */
    public static ArrayList<String> getOrderedPagePaths(Context context, String subDirName) {
        ArrayList<String> paths = new ArrayList<String>(609);
        for (int i = 0; i <= 608; i++) {
            int page = 608 - i;
            File found = findPageImage(context, subDirName, page);
            if (found != null) {
                paths.add(found.getAbsolutePath());
            } else {
                // Keep index alignment even if a single page is missing
                File fallbackDir = resolveSubDir(context, subDirName);
                String fallbackExt = "WI".equals(subDirName) ? ".png" : ".jpg";
                paths.add(new File(fallbackDir, "p" + page + fallbackExt).getAbsolutePath());
            }
        }
        return paths;
    }

    /**
     * Finds the .xls timing file for a surah (e.g. s1.xls) in HA or WA.
     */
    public static File findXlsFile(Context context, String riwayaSubDir, String surahName) {
        if (surahName == null || surahName.isEmpty()) return null;
        String fileName = surahName + ".xls";
        for (File dir : candidateSubDirs(context, riwayaSubDir)) {
            if (dir == null || !dir.exists()) continue;
            File f = new File(dir, fileName);
            if (f.exists() && f.length() > 0) {
                return f;
            }
        }
        return null;
    }

    /**
     * Finds the audio file for a surah (supports .wav, .mp3, .m4a, .ogg, .opus).
     */
    public static File findAudioFile(Context context, String riwayaSubDir, String surahName) {
        if (surahName == null || surahName.isEmpty()) return null;
        for (File dir : candidateSubDirs(context, riwayaSubDir)) {
            if (dir == null || !dir.exists()) continue;
            for (String ext : AUDIO_EXTS) {
                File f = new File(dir, surahName + ext);
                if (f.exists() && f.length() > 0) {
                    return f;
                }
            }
        }
        return null;
    }

    /**
     * Finds a font file inside QuranHW/font/, QuranHW/fonts/, or QuranHW/.
     */
    public static File findFontFile(Context context, String... names) {
        ArrayList<File> dirs = new ArrayList<File>();
        File internal = getInternalRoot(context);
        dirs.add(new File(internal, "font"));
        dirs.add(new File(internal, "fonts"));
        dirs.add(internal);

        if (canReadExternalStorage(context)) {
            File ext = getExternalRoot();
            dirs.add(new File(ext, "font"));
            dirs.add(new File(ext, "fonts"));
            dirs.add(new File(ext, "Font"));
            dirs.add(ext);
        }

        for (File dir : dirs) {
            if (!dir.exists() || !dir.isDirectory()) continue;
            for (String n : names) {
                File f = new File(dir, n);
                if (f.exists() && f.length() > 0) {
                    return f;
                }
            }
        }
        return null;
    }

    public static boolean hasPackHI(Context context) {
        return countMatchingFiles(candidateSubDirs(context, "HI"), IMAGE_EXTS) >= 604;
    }

    public static boolean hasPackWI(Context context) {
        return countMatchingFiles(candidateSubDirs(context, "WI"), IMAGE_EXTS) >= 604;
    }

    public static boolean hasPackFonts(Context context) {
        return countMatchingFiles(new File[]{
                new File(getInternalRoot(context), "font"),
                new File(getInternalRoot(context), "fonts"),
                canReadExternalStorage(context) ? new File(getExternalRoot(), "font") : null,
                canReadExternalStorage(context) ? new File(getExternalRoot(), "fonts") : null
        }, new String[]{".otf", ".ttf"}) >= 600;
    }

    public static boolean hasPackXls(Context context) {
        int ha = countMatchingFiles(candidateSubDirs(context, "HA"), new String[]{".xls"});
        int wa = countMatchingFiles(candidateSubDirs(context, "WA"), new String[]{".xls"});
        return ha >= 114 && wa >= 114;
    }

    public static boolean hasPackAudioHA(Context context) {
        return countMatchingFiles(candidateSubDirs(context, "HA"), AUDIO_EXTS) >= 114;
    }

    public static boolean hasPackAudioWA(Context context) {
        return countMatchingFiles(candidateSubDirs(context, "WA"), AUDIO_EXTS) >= 114;
    }

    public static boolean hasAsrModel(Context context) {
        long minBytes = 50L * 1024L * 1024L;
        File[] candidates = new File[]{
                new File(context.getFilesDir(), "v2_zipformer_zipformer_p_arabic_v3.int8.onnx"),
                new File(getInternalRoot(context), "zipformer_p_arabic_v3.int8.onnx"),
                canReadExternalStorage(context)
                        ? new File(getExternalRoot(), "zipformer_p_arabic_v3.int8.onnx")
                        : null,
                canReadExternalStorage(context)
                        ? new File(getExternalRoot(), "v2_zipformer_zipformer_p_arabic_v3.int8.onnx")
                        : null
        };
        for (File f : candidates) {
            if (f != null && f.exists() && f.length() >= minBytes) {
                return true;
            }
        }
        return false;
    }

    public static boolean hasEssentialPacks(Context context) {
        return (hasPackHI(context) || hasPackWI(context))
                && hasPackXls(context);
    }

    public static boolean hasAllOfflinePacks(Context context) {
        return hasEssentialPacks(context)
                && hasPackAudioHA(context)
                && hasPackAudioWA(context)
                && hasAsrModel(context);
    }

    private static File[] candidateSubDirs(Context context, String subDirName) {
        File internalSub = new File(getInternalRoot(context), subDirName);
        File extSub = canReadExternalStorage(context) ? new File(getExternalRoot(), subDirName) : null;
        return new File[]{internalSub, extSub};
    }

    private static boolean hasImagePages(File dir) {
        return countMatchingFiles(new File[]{dir}, IMAGE_EXTS) >= 604;
    }

    private static int countMatchingFiles(File[] dirs, String[] exts) {
        int maxCount = 0;
        for (File dir : dirs) {
            if (dir == null || !dir.exists() || !dir.isDirectory()) continue;
            File[] files = dir.listFiles();
            if (files == null) continue;
            int count = 0;
            for (File f : files) {
                if (!f.isFile() || f.length() == 0) continue;
                String name = f.getName().toLowerCase();
                for (String ext : exts) {
                    if (name.endsWith(ext)) {
                        count++;
                        break;
                    }
                }
            }
            if (count > maxCount) maxCount = count;
        }
        return maxCount;
    }
}
