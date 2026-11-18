// 数据库建表 SQL 和 DAO 层
// 注意：实际运行需要 Flutter 环境，此文件为结构预置

const String kDbName = 'healthmate.db';
const int kDbVersion = 1;

/// 建表 SQL
class DatabaseSchema {
  static const String createProfilesTable = '''
    CREATE TABLE IF NOT EXISTS profiles (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      avatar_path TEXT,
      birth_date TEXT,
      blood_type TEXT,
      allergies TEXT DEFAULT '',
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
  ''';

  static const String createRecordsTable = '''
    CREATE TABLE IF NOT EXISTS health_records (
      id TEXT PRIMARY KEY,
      profile_id TEXT NOT NULL,
      event_time TEXT NOT NULL,
      upload_time TEXT NOT NULL,
      source TEXT NOT NULL,
      type TEXT NOT NULL,
      content TEXT NOT NULL,
      raw_file_path TEXT,
      structured TEXT DEFAULT '{}',
      tags TEXT DEFAULT '',
      is_archived INTEGER DEFAULT 0,
      is_deleted INTEGER DEFAULT 0,
      deleted_at TEXT,
      FOREIGN KEY (profile_id) REFERENCES profiles(id)
    )
  ''';

  static const String createMedicationsTable = '''
    CREATE TABLE IF NOT EXISTS medications (
      id TEXT PRIMARY KEY,
      profile_id TEXT NOT NULL,
      name TEXT NOT NULL,
      dosage TEXT,
      frequency TEXT,
      purpose TEXT,
      is_active INTEGER DEFAULT 1,
      start_date TEXT,
      FOREIGN KEY (profile_id) REFERENCES profiles(id)
    )
  ''';

  static const String createImplantsTable = '''
    CREATE TABLE IF NOT EXISTS implants (
      id TEXT PRIMARY KEY,
      profile_id TEXT NOT NULL,
      name TEXT NOT NULL,
      brand TEXT,
      implant_date TEXT,
      notes TEXT,
      FOREIGN KEY (profile_id) REFERENCES profiles(id)
    )
  ''';

  static const String createConditionsTable = '''
    CREATE TABLE IF NOT EXISTS conditions (
      id TEXT PRIMARY KEY,
      profile_id TEXT NOT NULL,
      name TEXT NOT NULL,
      diagnosed_year TEXT,
      notes TEXT,
      FOREIGN KEY (profile_id) REFERENCES profiles(id)
    )
  ''';

  static const String createRemindersTable = '''
    CREATE TABLE IF NOT EXISTS reminders (
      id TEXT PRIMARY KEY,
      profile_id TEXT NOT NULL,
      medication_id TEXT,
      title TEXT NOT NULL,
      times TEXT NOT NULL,
      is_active INTEGER DEFAULT 1,
      created_at TEXT NOT NULL,
      FOREIGN KEY (profile_id) REFERENCES profiles(id)
    )
  ''';

  /// 所有建表语句（按依赖顺序）
  static const List<String> allTables = [
    createProfilesTable,
    createRecordsTable,
    createMedicationsTable,
    createImplantsTable,
    createConditionsTable,
    createRemindersTable,
  ];

  /// 索引：加快时间轴查询（按档案+时间排序）
  static const String createIndexes = '''
    CREATE INDEX IF NOT EXISTS idx_records_profile_time
      ON health_records(profile_id, event_time DESC);
    CREATE INDEX IF NOT EXISTS idx_records_deleted
      ON health_records(is_deleted, profile_id);
  ''';
}
