package quran.hb.com.quran;

import com.recitequran.app.R;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.os.Build;
import android.os.Bundle;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.TextView;

import java.io.IOException;

public class LandMark extends Activity {
    DbHelper db;
    SQLiteDatabase SQLdb;
    int lastP, ri1, ri2, ri3;
    String lastPt, rt1, rt2, rt3;
    public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.landmark);
        applyFullscreen();
        TextView tv_pc = (TextView) findViewById(R.id.tv_pc);

        Button btn_O1 = (Button) findViewById(R.id.btn_O1);
        TextView tv_p1 = (TextView) findViewById(R.id.tv_p1);
        Button btn_C1 = (Button) findViewById(R.id.btn_C1);

        Button btn_O2 = (Button) findViewById(R.id.btn_O2);
        TextView tv_p2 = (TextView) findViewById(R.id.tv_p2);
        Button btn_C2 = (Button) findViewById(R.id.btn_C2);

        Button btn_O3 = (Button) findViewById(R.id.btn_O3);
        TextView tv_p3 = (TextView) findViewById(R.id.tv_p3);
        Button btn_C3 = (Button) findViewById(R.id.btn_C3);

        try {
            db = new DbHelper(this);
        } catch (IOException e2) {
            e2.printStackTrace();
        }

        try {
            db.createdatabase();
        } catch (IOException e) {
            e.printStackTrace();
        }


        Cursor curI;
        db.opendatabase();
        curI = db.inrawQuery("SELECT * FROM tb_indice", null);
        curI.moveToFirst();
        lastP = curI.getInt(0);
        ri1=curI.getInt(2);
        rt1=curI.getString(3);
        ri2=curI.getInt(4);
        rt2=curI.getString(5);
        ri3=curI.getInt(6);
        rt3=curI.getString(7);
        curI.close();

        Cursor curQ;
        curQ = db.qrrawQuery("SELECT * FROM tb_q", null);
        curQ.moveToFirst();

        int j = 0;
        do {
            if (curQ.getInt(0) == lastP) {
                //lastPt = curQ.getString(3);
                break;
            }
            curQ.moveToNext();
            j++;
        } while (j < 609);
        lastPt = curQ.getString(3);

        tv_pc.setText("الصفحة الحالية\nسورة " + lastPt + "\nالصفحة " + lastP);
        tv_p1.setText("حفص: سورة " + rt1 + "\nالصفحة " + ri1);
        tv_p2.setText("ورش: سورة " + rt2 + "\nالصفحة " + ri2);
        tv_p3.setText("سورة " + rt3 + "\nالصفحة " + ri3);

        btn_O1.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View arg0) {
                //Toast.makeText(getApplicationContext(), "القائمة", Toast.LENGTH_SHORT).show();
                SQLdb = openOrCreateDatabase("db_quran.sqlite", Context.MODE_PRIVATE, null);
                SQLdb.execSQL("UPDATE tb_indice SET last_page = " + ri1 + ", last_riwaya = 1");
                finish();
                Intent intent = new Intent(LandMark.this, QMain.class);
                startActivity(intent);
            }
        });

        btn_O2.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View arg0) {
                //Toast.makeText(getApplicationContext(), "القائمة", Toast.LENGTH_SHORT).show();
                SQLdb = openOrCreateDatabase("db_quran.sqlite", Context.MODE_PRIVATE, null);
                SQLdb.execSQL("UPDATE tb_indice SET last_page = " + ri2 + ", last_riwaya = 2");
                finish();
                Intent intent = new Intent(LandMark.this, QMain.class);
                startActivity(intent);
            }
        });

        btn_O3.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View arg0) {
                //Toast.makeText(getApplicationContext(), "القائمة", Toast.LENGTH_SHORT).show();
                SQLdb = openOrCreateDatabase("db_quran.sqlite", Context.MODE_PRIVATE, null);
                SQLdb.execSQL("UPDATE tb_indice SET last_page = " + ri3 + "");
                finish();
                Intent intent = new Intent(LandMark.this, QMain.class);
                startActivity(intent);
            }
        });

        btn_C1.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View arg0) {
                //Toast.makeText(getApplicationContext(), ""+lastPt, Toast.LENGTH_SHORT).show();
                SQLdb = openOrCreateDatabase("db_quran.sqlite", Context.MODE_PRIVATE, null);
                SQLdb.execSQL("UPDATE tb_indice SET ri1 = " + lastP + ", rt1 = '" + lastPt + "'");
                finish();
                Intent intent = new Intent(LandMark.this, QMain.class);
                startActivity(intent);
            }
        });

        btn_C2.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View arg0) {
                //Toast.makeText(getApplicationContext(), ""+lastPt, Toast.LENGTH_SHORT).show();
                SQLdb = openOrCreateDatabase("db_quran.sqlite", Context.MODE_PRIVATE, null);
                SQLdb.execSQL("UPDATE tb_indice SET ri2 = " + lastP + ", rt2 = '" + lastPt + "'");
                finish();
                Intent intent = new Intent(LandMark.this, QMain.class);
                startActivity(intent);
            }
        });

        btn_C3.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View arg0) {
                //Toast.makeText(getApplicationContext(), ""+lastPt, Toast.LENGTH_SHORT).show();
                SQLdb = openOrCreateDatabase("db_quran.sqlite", Context.MODE_PRIVATE, null);
                SQLdb.execSQL("UPDATE tb_indice SET ri3 = " + lastP + ", rt3 = '" + lastPt + "'");
                finish();
                Intent intent = new Intent(LandMark.this, QMain.class);
                startActivity(intent);
            }
        });

    }


    private void applyFullscreen() {
        WindowInsetsHelper.applySystemWindowInsets(this);
    }

    @Override
    protected void onResume() {
        super.onResume();
        applyFullscreen();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            applyFullscreen();
        }
    }

    @Override
    public void onBackPressed() {
        Intent intent = new Intent(this, QMain.class);
        intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        startActivity(intent);
        finish();
    }

    @Override
    public boolean onKeyUp( int keyCode, KeyEvent event )
    {
        if( keyCode == KeyEvent.KEYCODE_BACK )
        {
            onBackPressed();
            return true;
        }
        return super.onKeyUp( keyCode, event );
    }
}
