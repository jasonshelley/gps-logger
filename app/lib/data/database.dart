import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

const int schemaVersion = 5;

/// Opens (and creates or upgrades) the app's SQLite database.
/// [factory] lets tests pass the in-memory FFI factory.
Future<Database> openAppDatabase({DatabaseFactory? factory, String? path}) async {
  final f = factory ?? databaseFactory;
  final dbPath = path ?? p.join(await f.getDatabasesPath(), 'catch_log.db');
  await backupBeforeUpgrade(f, dbPath);
  return f.openDatabase(
    dbPath,
    options: OpenDatabaseOptions(
      version: schemaVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, _) async {
        await _create(db);
        await _createSettings(db);
        await _createStreams(db);
      },
      onUpgrade: (db, from, to) async {
        if (from < 2) await _createSettings(db);
        if (from < 3) {
          // Distance and time by the movement rule (docs/metrics.md). Filled
          // in, with every trip's distance recomputed, by
          // Repository.upgradeTrips() at the next start. A version 2
          // database keeps its unused logged_s column.
          await db.execute('ALTER TABLE trips ADD COLUMN water_s INTEGER');
        }
        if (from < 4) await _createStreams(db);
        if (from < 5) {
          // The movement threshold changed (REQ-MOVE-002 v2). Clearing
          // water_s makes Repository.upgradeTrips() recompute every trip's
          // distance and time on the water at the next start.
          await db.execute('UPDATE trips SET water_s = NULL');
        }
      },
    ),
  );
}

Future<void> _create(Database db) async {
  final b = db.batch();
  // One row per file received from the logger. The same name can arrive more
  // than once (the logger appends later rows of a day it already sent), so
  // files are keyed by name and CRC.
  b.execute('''
    CREATE TABLE files (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      crc INTEGER NOT NULL,
      size INTEGER NOT NULL,
      received_at INTEGER NOT NULL,
      confirmed_at INTEGER,
      path TEXT,
      points INTEGER NOT NULL DEFAULT 0,
      catches INTEGER NOT NULL DEFAULT 0,
      UNIQUE(name, crc)
    )''');
  // Track points, keyed by time (ms since epoch, UTC). The logger never writes
  // two points in the same second, so time is unique and makes imports idempotent.
  b.execute('''
    CREATE TABLE points (
      t INTEGER PRIMARY KEY,
      lat REAL NOT NULL,
      lon REAL NOT NULL,
      alt REAL,
      speed REAL,
      course REAL,
      hdop REAL,
      sats INTEGER,
      file_id INTEGER REFERENCES files(id)
    )''');
  b.execute('''
    CREATE TABLE catches (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      t INTEGER,
      angler TEXT NOT NULL,
      lat REAL,
      lon REAL,
      alt REAL,
      fix_age INTEGER,
      file_id INTEGER REFERENCES files(id),
      UNIQUE(t, angler)
    )''');
  b.execute('CREATE INDEX catches_t ON catches(t)');
  // Derived from points and catches; rebuilt after each import.
  // id = start time in ms, so it stays stable as long as the start does.
  b.execute('''
    CREATE TABLE trips (
      id INTEGER PRIMARY KEY,
      end_t INTEGER NOT NULL,
      distance_m REAL NOT NULL,
      moving_s INTEGER NOT NULL, -- unused since version 3, always 0
      water_s INTEGER,
      max_speed REAL,
      points INTEGER NOT NULL,
      catches TEXT NOT NULL,
      min_lat REAL, min_lon REAL, max_lat REAL, max_lon REAL
    )''');
  // Open-Meteo responses per trip, cached so a trip opens offline.
  b.execute('''
    CREATE TABLE trip_conditions (
      trip_id INTEGER PRIMARY KEY,
      fetched_at INTEGER NOT NULL,
      lat REAL NOT NULL,
      lon REAL NOT NULL,
      weather TEXT,
      marine TEXT
    )''');
  await b.commit(noResult: true);
}

/// Version 2: small key-value settings, such as the trip meter's reset time.
Future<void> _createSettings(Database db) =>
    db.execute('CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)');

/// Version 4: the logger's data streams (docs/data-format.md), synced with
/// protocol v5. Catches are worked out from the events and kept in
/// `catches`, keyed by `event_key` so their ids (which photos hang off) stay
/// put from one sync to the next.
Future<void> _createStreams(Database db) async {
  final b = db.batch();
  // How much of each day's file this phone has, and how far its rows have
  // been read (up to the last whole row). The bytes themselves are kept in
  // the app's files, under logs/streams.
  b.execute('''
    CREATE TABLE IF NOT EXISTS segments (
      stream INTEGER NOT NULL,
      day INTEGER NOT NULL,
      size INTEGER NOT NULL,
      parsed INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (stream, day)
    )''');
  // Every events row. key is the row as written (less its check), so the
  // same row arriving twice is stored once.
  b.execute('''
    CREATE TABLE IF NOT EXISTS events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      key TEXT NOT NULL UNIQUE,
      t INTEGER,
      boot INTEGER,
      uptime_ms INTEGER,
      type TEXT NOT NULL,
      button INTEGER,
      person_id INTEGER,
      name TEXT,
      lat REAL,
      lon REAL,
      fix_age INTEGER,
      detail TEXT NOT NULL
    )''');
  b.execute('CREATE INDEX IF NOT EXISTS events_type ON events(type)');
  b.execute('''
    CREATE TABLE IF NOT EXISTS power (
      boot INTEGER NOT NULL,
      uptime_ms INTEGER NOT NULL,
      t INTEGER,
      mv INTEGER NOT NULL,
      source TEXT NOT NULL,
      mode TEXT NOT NULL,
      backlight INTEGER,
      PRIMARY KEY (boot, uptime_ms)
    )''');
  // The people who fish, by the logger's permanent person id. The list on
  // the buttons is in settings (anglers_buttons).
  b.execute('''
    CREATE TABLE IF NOT EXISTS people (
      id INTEGER PRIMARY KEY,
      name TEXT NOT NULL,
      colour INTEGER NOT NULL
    )''');
  final have = {for (final r in await db.rawQuery('PRAGMA table_info(catches)')) r['name'] as String};
  for (final (col, type) in [('event_key', 'TEXT'), ('person_id', 'INTEGER'), ('button', 'INTEGER')]) {
    if (!have.contains(col)) b.execute('ALTER TABLE catches ADD COLUMN $col $type');
  }
  b.execute('CREATE UNIQUE INDEX IF NOT EXISTS catches_event_key ON catches(event_key)');
  await b.commit(noResult: true);
}

/// Before an app update changes the database's schema, copies the file to
/// `catch_log.db.v<old version>.bak` next to it, so the trips survive a bad
/// upgrade. Updates now arrive from the boat with no PC to hand, so this is
/// the way back. Does nothing for a new or in-memory database.
@visibleForTesting
Future<void> backupBeforeUpgrade(DatabaseFactory f, String dbPath) async {
  if (dbPath == inMemoryDatabasePath) return;
  final file = File(dbPath);
  if (!await file.exists()) return;
  try {
    final db = await f.openDatabase(dbPath, options: OpenDatabaseOptions(readOnly: true));
    final v = await db.getVersion();
    await db.close();
    if (v > 0 && v < schemaVersion) {
      final bak = File('$dbPath.v$v.bak');
      if (!await bak.exists()) await file.copy(bak.path);
      debugPrint('[db] schema $v -> $schemaVersion: backed up to ${bak.path}');
    }
  } catch (e) {
    debugPrint('[db] backup before upgrade failed: $e'); // never stop the app opening
  }
}
