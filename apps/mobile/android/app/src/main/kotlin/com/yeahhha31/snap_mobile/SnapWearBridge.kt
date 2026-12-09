package com.yeahhha31.snap_mobile

import android.content.Context
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.DataMapItem
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable
import java.util.UUID
import org.json.JSONObject

class SnapWearBridge(private val context: Context, private val onChange: () -> Unit) {
    private val client = Wearable.getDataClient(context)
    private val requests = mutableMapOf<String, Pair<android.net.Uri, Map<String, Any?>>>()
    private val listener = DataClient.OnDataChangedListener { events ->
        if (events.any { it.dataItem.uri.path?.startsWith("/snap/watch-draft/") == true }) refresh()
    }

    fun start() {
        client.addListener(listener)
        refresh()
    }

    fun stop() {
        client.removeListener(listener)
    }

    fun publish(value: Map<String, Any?>) {
        val request = PutDataMapRequest.create("/snap/companion")
        request.dataMap.putString("json", JSONObject(value).toString())
        client.putDataItem(request.asPutDataRequest().setUrgent())
    }

    fun refresh() {
        client.dataItems.addOnSuccessListener { rows ->
            var changed = false
            try {
                for (item in rows) {
                    val path = item.uri.path ?: continue
                    if (!path.startsWith("/snap/watch-draft/")) continue
                    val id = path.substringAfterLast('/')
                    val json = runCatching {
                        UUID.fromString(id)
                        JSONObject(DataMapItem.fromDataItem(item).dataMap.getString("json") ?: "")
                    }.getOrNull() ?: continue
                    if (json.optString("id") != id || requests.containsKey(id)) continue
                    changed = true
                    requests[id] = item.uri to json.keys().asSequence().associateWith { key ->
                        json.opt(key).let { if (it == JSONObject.NULL) null else it }
                    }
                }
                if (changed) onChange()
            } finally {
                rows.release()
            }
        }
    }

    fun drafts(): List<Map<String, Any?>> = requests.values.map { it.second }

    fun acknowledge(id: String) {
        val record = requests.remove(id) ?: return
        client.deleteDataItems(record.first)
    }
}
