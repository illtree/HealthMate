import 'dart:io';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import '../encryption/encryption_service.dart';
import 'database_schema.dart';

/// 数据库核心管理器（单例）
///
/// 职责：
/// - 初始化加密 SQLite 数据库
/// - 管理数据库版本迁移
/// - 提供全局唯一的 Database 实例
///
/// 性能说明：
/// sqflite 内部已使用独立线程处理 I/O，
/// 简单 CRUD 操作无需额外 compute()。
/// 批量操作（导入/导出）请在调用方使用 compute()。
class DatabaseHelper {
  static DatabaseHelper? _instance;
  static Database? _db;
  static Future<Database>? _initFuture;

  DatabaseHelper._();

  static DatabaseHelper get instance {
    _instance ??= DatabaseHelper._();
    return _instance!;
  }

  /// 获取已初始化的数据库实例（并发安全，确保只会初始化一次）
  Future<Database> get database async {
    if (_db != null && _db!.isOpen) {
      return _db!;
    }
    _initFuture ??= _initDatabase().then((db) {
      _db = db;
      return db;
    }).catchError((Object e, StackTrace st) {
      _initFuture = null;
      _db = null;
      Error.throwWithStackTrace(e, st);
    });
    return _initFuture!;
  }

  Future<Database> _initDatabase() async {
    final appDir = await getApplicationDocumentsDirectory();
    final dbPath = join(appDir.path, kDbName);

    // 获取加密密钥（首次自动生成）
    final encryptionKey = await EncryptionService().getDatabaseKey();

    return await openDatabase(
      dbPath,
      password: encryptionKey,
      version: kDbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onConfigure: _onConfigure,
    );
  }

  /// 启用外键约束（性能：关联查询不漏数据）
  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    // 性能优化：WAL 模式（Write-Ahead Logging）
    // 注意：PRAGMA journal_mode = WAL 会返回结果行，sqflite_sqlcipher 必须用 rawQuery
    await db.rawQuery('PRAGMA journal_mode = WAL');
  }

  /// 首次创建数据库：建所有表
  Future<void> _onCreate(Database db, int version) async {
    final batch = db.batch();
    for (final sql in DatabaseSchema.allTables) {
      batch.execute(sql);
    }
    // 创建索引（提升时间轴查询速度）
    batch.execute(DatabaseSchema.createIndexes);
    await batch.commit(noResult: true);
  }

  /// 数据库版本升级（后续版本添加新表/新字段）
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // v0.1 → v0.2 等升级脚本在此添加
  }

  /// 关闭数据库（测试用，生产环境不需要调用）
  Future<void> close() async {
    _initFuture = null;
    await _db?.close();
    _db = null;
  }

  /// 重置本地数据库文件（仅在密钥丢失/文件损坏无法打开且用户确认后调用）
  Future<void> resetDatabase() async {
    await close();
    final appDir = await getApplicationDocumentsDirectory();
    final dbPath = join(appDir.path, kDbName);
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final file = File('$dbPath$suffix');
      if (await file.exists()) {
        await file.delete();
      }
    }
  }
}
