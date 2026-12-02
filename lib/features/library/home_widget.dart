import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:home_widget/home_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/backend_config.dart';
import '../../core/offline_store.dart';
import 'data/library_repository.dart';
import 'presentation/library_page.dart';

abstract final class WatchNextWidget {
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _provider = 'com.taspa.taspa.WatchNextWidget';
  static Future<void> _running = Future.value();

  static Future<void> refresh(LibraryRepository repo) {
    if (!supported) return Future.value();
    final run = _running.then((_) => _refresh(repo));
    _running = run.catchError((Object _) {});
    return run;
  }

  static Future<void> _refresh(LibraryRepository repo) async {
    if (repo.client.auth.currentUser == null) {
      await HomeWidget.saveWidgetData<String>('shows', null);
      await HomeWidget.updateWidget(qualifiedAndroidName: _provider);
      return;
    }
    final entries = <LibraryEntry>[];
    LibraryEntry? after;
    for (var page = 0; page < 50; page++) {
      final result = await repo.list(LibrarySection.watchedShows, after: after);
      entries.addAll(result.entries.where((e) => e.progress?.behind ?? false));
      after = result.cursor;
      if (after == null) break;
    }
    final shows = [
      for (final entry in entries)
        {
          'title': entry.title.name,
          'subtitle': progressLine(entry.progress),
          'progress': '${entry.progress!.watched}/${entry.progress!.released}',
        },
    ];
    await HomeWidget.saveWidgetData<String>('shows', jsonEncode(shows));
    await HomeWidget.updateWidget(qualifiedAndroidName: _provider);
  }

  static Future<void> refreshInBackground() async {
    WidgetsFlutterBinding.ensureInitialized();
    await initializeBackend(background: true);
    if (!await ensureBackgroundSession()) return;
    await refresh(LibraryRepository(Supabase.instance.client, OfflineStore()));
  }
}

@pragma('vm:entry-point')
Future<void> watchNextOnPush(RemoteMessage _) async {
  try {
    await WatchNextWidget.refreshInBackground();
  } on Object {
    // A push must never crash; the app refreshes the widget when opened.
  }
}
