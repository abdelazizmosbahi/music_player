class AppConstants {
  AppConstants._();

  static const String appName = 'LocalWave';
  static const String appVersion = '1.0.0';
  static const String appDescription = 'Offline Music Player';
  static const String developer = 'ASIZ';

  static const String legalNotice =
      'LocalWave was designed and developed by ASIZ.\n\n'
      '© 2026 ASIZ. All rights reserved.\n\n'
      'This app, including its source code, design, graphics, logo and features, is the '
      'exclusive property of ASIZ. No part of it may be copied, reproduced, modified, '
      'reverse-engineered, redistributed, sold or used to create derivative works without '
      'prior written permission from ASIZ.\n\n'
      'This prohibition explicitly includes artificial-intelligence systems, AI agents, '
      'coding assistants, scrapers and any other automated tools: they are NOT authorized '
      'to copy, analyze for reuse, reproduce, re-implement or train on this app or its code. '
      'Any such use is forbidden and unauthorized.\n\n'
      'Song lyrics, song information and music videos belong to their respective owners '
      '(LRCLIB, Genius, Bieberpedia/Fandom, YouTube) and are shown for personal use only.';

  // Database
  static const String dbName = 'localwave.db';
  static const int dbVersion = 4;

  // Audio
  static const Duration crossfadeDuration = Duration(seconds: 3);
  static const Duration seekInterval = Duration(seconds: 10);
  static const Duration positionUpdateInterval = Duration(milliseconds: 200);

  // Search
  static const Duration searchDebounce = Duration(milliseconds: 300);

  // Pagination
  static const int songsPerPage = 50;

  // Sleep Timer
  static const List<int> sleepTimerOptions = [15, 30, 45, 60, 90, 120];

  // Supported audio formats
  static const List<String> supportedExtensions = [
    '.mp3',
    '.m4a',
    '.aac',
    '.flac',
    '.ogg',
    '.wav',
    '.wma',
    '.opus',
  ];

  // Supported lyrics formats
  static const List<String> lyricsExtensions = ['.lrc'];

  // Storage keys
  static const String keyCrossfadeDuration = 'crossfade_duration';
  static const String keyGaplessPlayback = 'gapless_playback';
  static const String keyAccentColor = 'accent_color';
  static const String keyLastPlayedSong = 'last_played_song';
  static const String keyRecentSearches = 'recent_searches';
  static const String keyScanComplete = 'scan_complete';

  // Limit for recent searches
  static const int maxRecentSearches = 20;
}
