package com.yeahhha31.snap_mobile.wear;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.os.Bundle;
import android.text.InputType;
import android.view.Gravity;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.TextView;
import com.google.android.gms.wearable.DataClient;
import com.google.android.gms.wearable.DataEvent;
import com.google.android.gms.wearable.DataEventBuffer;
import com.google.android.gms.wearable.DataMapItem;
import com.google.android.gms.wearable.PutDataMapRequest;
import com.google.android.gms.wearable.Wearable;
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.UUID;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

public class WearSnapActivity extends Activity implements DataClient.OnDataChangedListener {
    private JSONObject snapshot = new JSONObject();
    private DataClient data;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        data = Wearable.getDataClient(this);
        accept(getPreferences(MODE_PRIVATE).getString("companion", "{}"));
    }

    @Override protected void onStart() {
        super.onStart();
        data.addListener(this);
        data.getDataItems().addOnSuccessListener(rows -> {
            try {
                for (var item : rows) {
                    if ("/snap/companion".equals(item.getUri().getPath())) {
                        accept(DataMapItem.fromDataItem(item).getDataMap().getString("json", "{}"));
                    }
                }
            } finally {
                rows.release();
            }
        });
    }

    @Override protected void onStop() {
        data.removeListener(this);
        super.onStop();
    }

    @Override public void onDataChanged(DataEventBuffer events) {
        for (DataEvent event : events) {
            var item = event.getDataItem();
            if (event.getType() == DataEvent.TYPE_CHANGED &&
                "/snap/companion".equals(item.getUri().getPath())) {
                String value = DataMapItem.fromDataItem(item).getDataMap().getString("json", "{}");
                runOnUiThread(() -> accept(value));
            }
        }
    }

    private void accept(String value) {
        try {
            snapshot = new JSONObject(value);
            getPreferences(MODE_PRIVATE).edit().putString("companion", value).apply();
        } catch (JSONException ignored) {
            snapshot = new JSONObject();
        }
        render();
    }

    private boolean active() {
        return snapshot.optLong("accessUntil", 0) > System.currentTimeMillis();
    }

    private String label(String key, String fallback) {
        JSONObject labels = snapshot.optJSONObject("labels");
        return labels == null ? fallback : labels.optString(key, fallback);
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private TextView text(String value, int size) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextColor(Color.WHITE);
        view.setTextSize(size);
        view.setGravity(Gravity.CENTER);
        view.setPadding(0, dp(4), 0, dp(4));
        return view;
    }

    private void render() {
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Color.BLACK);
        LinearLayout rows = new LinearLayout(this);
        rows.setOrientation(LinearLayout.VERTICAL);
        rows.setGravity(Gravity.CENTER_HORIZONTAL);
        rows.setPadding(dp(20), dp(12), dp(20), dp(24));
        scroll.addView(rows);

        rows.addView(text("$nap", 15));
        if (!active()) {
            rows.addView(text("Snap Plus", 19));
            rows.addView(text(label("refresh", "Refresh on phone"), 12));
            setContentView(scroll);
            return;
        }
        rows.addView(text(label("budget", "Available today"), 13));
        JSONArray budget = snapshot.optJSONArray("budget");
        if (budget != null) {
            for (int i = 0; i < budget.length(); i++) {
                TextView amount = text(budget.optString(i), 22);
                amount.setTypeface(null, Typeface.BOLD);
                rows.addView(amount);
            }
        }

        LinearLayout actions = new LinearLayout(this);
        actions.setGravity(Gravity.CENTER);
        addAction(actions, "income", "↙", "Income");
        addAction(actions, "expense", "↗", "Expense");
        rows.addView(actions);
        JSONArray goals = snapshot.optJSONArray("goals");
        if (goals != null && goals.length() > 0) {
            rows.addView(text(label("goals", "Goals"), 13));
            for (int i = 0; i < goals.length(); i++) {
                JSONObject goal = goals.optJSONObject(i);
                if (goal == null) continue;
                rows.addView(text(goal.optString("name"), 12));
                ProgressBar progress = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
                progress.setLayoutParams(new LinearLayout.LayoutParams(dp(108), dp(8)));
                progress.setProgressTintList(ColorStateList.valueOf(Color.WHITE));
                progress.setProgress(goal.optInt("progress"));
                rows.addView(progress);
            }
        }
        JSONArray payments = snapshot.optJSONArray("payments");
        if (payments != null && payments.length() > 0) {
            rows.addView(text(label("payments", "Payments"), 13));
            for (int i = 0; i < payments.length(); i++) rows.addView(text(payments.optString(i), 12));
        }
        setContentView(scroll);
    }

    private void addAction(LinearLayout row, String kind, String icon, String fallback) {
        Button button = new Button(this);
        button.setText(icon);
        button.setTextSize(20);
        button.setContentDescription(label(kind, fallback));
        button.setOnClickListener(v -> showEntry(kind, fallback));
        row.addView(button, new LinearLayout.LayoutParams(dp(56), dp(44)));
    }

    private void showEntry(String kind, String fallback) {
        if (!active()) return;
        JSONArray accounts = snapshot.optJSONArray("accounts");
        if (accounts == null || accounts.length() == 0) return;
        ArrayList<String> labels = new ArrayList<>();
        for (int i = 0; i < accounts.length(); i++) {
            JSONObject item = accounts.optJSONObject(i);
            labels.add(item == null ? "" : item.optString("name") + " · " + item.optString("currency"));
        }
        Spinner account = new Spinner(this);
        account.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, labels));
        EditText amount = new EditText(this);
        amount.setHint(label("amount", "Amount"));
        amount.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL);
        EditText note = new EditText(this);
        note.setHint(label("note", "Note"));
        LinearLayout form = new LinearLayout(this);
        form.setOrientation(LinearLayout.VERTICAL);
        form.addView(account);
        form.addView(amount);
        form.addView(note);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(label(kind, fallback))
            .setView(form).setNegativeButton(android.R.string.cancel, null)
            .setPositiveButton(label("save", "Save"), null).create();
        dialog.setOnShowListener(v -> dialog.getButton(AlertDialog.BUTTON_POSITIVE)
            .setOnClickListener(button -> {
                JSONObject selected = accounts.optJSONObject(account.getSelectedItemPosition());
                if (selected == null || !active()) return;
                String value = amount.getText().toString().trim().replace(',', '.');
                try {
                    if (!value.matches("[0-9]{1,15}(\\.[0-9]+)?") ||
                        new BigDecimal(value).signum() <= 0) {
                        amount.setError(label("amount", "Amount"));
                        return;
                    }
                    String id = UUID.randomUUID().toString();
                    JSONObject entry = new JSONObject()
                        .put("id", id).put("kind", kind).put("account", selected.optString("id"))
                        .put("amount", value).put("note", note.getText().toString())
                        .put("owner", snapshot.optString("owner")).put("date", System.currentTimeMillis());
                    PutDataMapRequest request = PutDataMapRequest.create("/snap/watch-draft/" + id);
                    request.getDataMap().putString("json", entry.toString());
                    button.setEnabled(false);
                    data.putDataItem(request.asPutDataRequest().setUrgent()).addOnSuccessListener(item -> {
                        dialog.dismiss();
                        new AlertDialog.Builder(this).setMessage(label("pending", "Waiting to sync"))
                            .setPositiveButton(android.R.string.ok, null).show();
                    }).addOnFailureListener(error -> {
                        button.setEnabled(true);
                        amount.setError(label("refresh", "Refresh on phone"));
                    });
                } catch (JSONException | NumberFormatException ignored) {
                    amount.setError(label("amount", "Amount"));
                }
            }));
        dialog.show();
    }
}
