package com.taspa.taspa

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray

/** Data is written by lib/features/library/home_widget.dart through home_widget. */
class WatchNextWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { render(context, manager, it) }
        manager.notifyAppWidgetViewDataChanged(ids, R.id.list)
    }

    companion object {
        /** null when signed out. */
        fun shows(context: Context): JSONArray? =
            HomeWidgetPlugin.getData(context).getString("shows", null)?.let(::JSONArray)

        private fun openLibrary(context: Context, mutable: Boolean): PendingIntent {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("com.taspa.taspa://library"))
                .setClass(context, MainActivity::class.java)
            // Row clicks merge a fill-in intent, which needs a mutable template on Android 12+.
            val mutability = if (mutable && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_IMMUTABLE
            }
            return PendingIntent.getActivity(
                context,
                if (mutable) 1 else 0,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or mutability,
            )
        }

        private fun render(context: Context, manager: AppWidgetManager, id: Int) {
            val shows = shows(context)
            val views = RemoteViews(context.packageName, R.layout.watch_next_widget)
            views.setTextViewText(R.id.count, if (shows != null && shows.length() > 0) "${shows.length()} to watch" else "")
            views.setTextViewText(
                R.id.empty,
                if (shows == null) "Open Taspa to sign in" else "All caught up",
            )
            val adapter = Intent(context, WatchNextService::class.java)
            @Suppress("DEPRECATION")
            views.setRemoteAdapter(R.id.list, adapter)
            views.setEmptyView(R.id.list, R.id.empty)
            views.setOnClickPendingIntent(R.id.root, openLibrary(context, mutable = false))
            views.setPendingIntentTemplate(R.id.list, openLibrary(context, mutable = true))
            manager.updateAppWidget(id, views)
        }
    }
}

class WatchNextService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = Rows(applicationContext)

    private class Rows(private val context: Context) : RemoteViewsFactory {
        private var shows = JSONArray()

        override fun onCreate() {}

        override fun onDataSetChanged() {
            shows = WatchNextWidget.shows(context) ?: JSONArray()
        }

        override fun onDestroy() {}

        override fun getCount() = shows.length()

        override fun getViewAt(position: Int): RemoteViews {
            val row = RemoteViews(context.packageName, R.layout.watch_next_row)
            val show = shows.optJSONObject(position) ?: return row
            row.setTextViewText(R.id.title, show.optString("title"))
            row.setTextViewText(R.id.progress, " · ${show.optString("progress")}")
            row.setTextViewText(R.id.subtitle, show.optString("subtitle"))
            row.setOnClickFillInIntent(R.id.row, Intent())
            return row
        }

        override fun getLoadingView(): RemoteViews? = null

        override fun getViewTypeCount() = 1

        override fun getItemId(position: Int) = position.toLong()

        override fun hasStableIds() = false
    }
}
