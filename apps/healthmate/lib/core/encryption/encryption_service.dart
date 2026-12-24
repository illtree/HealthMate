import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 加密密钥管理服务
///
/// 职责：生成、存储、读取 SQLCipher 数据库加密密钥。
/// 密钥存储在 Android Keystore（通过 FlutterSecureStorage），
/// 即使手机丢失，没有 Keystore 也无法解密数据库。
class EncryptionService {
  static const String _dbKeyAlias = 'healthmate_db_key';
  static const int _keyLength = 32; // 256-bit
  static Future<String>? _inFlightKeyFuture;

  final FlutterSecureStorage _storage;

  EncryptionService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
            );

  /// 获取数据库加密密钥（并发安全，避免首次启动多线程同时生成不同密钥）
  /// 首次调用时自动生成并存储；后续调用直接读取。
  Future<String> getDatabaseKey() {
    if (_inFlightKeyFuture != null) {
      return _inFlightKeyFuture!;
    }
    final future = _getOrCreateDatabaseKey().whenComplete(() {
      _inFlightKeyFuture = null;
    });
    _inFlightKeyFuture = future;
    return future;
  }

  Future<String> _getOrCreateDatabaseKey() async {
    try {
      final existing = await _storage.read(key: _dbKeyAlias);
      if (existing != null && existing.isNotEmpty) {
        return existing;
      }
      // 首次启动：生成随机密钥
      final newKey = _generateRandomKey();
      await _storage.write(key: _dbKeyAlias, value: newKey);
      return newKey;
    } catch (e) {
      throw EncryptionException('无法读取或创建数据库密钥: $e');
    }
  }

  /// 生成安全随机密钥（十六进制字符串）
  String _generateRandomKey() {
    final random = Random.secure();
    final bytes = List<int>.generate(_keyLength, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// 检查密钥是否已存在（用于诊断）
  Future<bool> hasKey() async {
    final key = await _storage.read(key: _dbKeyAlias);
    return key != null && key.isNotEmpty;
  }
}

class EncryptionException implements Exception {
  final String message;
  const EncryptionException(this.message);

  @override
  String toString() => 'EncryptionException: $message';
}
