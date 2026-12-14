/// 关键设置键值存储 - 思谛 STDeel（v0.9.9）
///
/// 用 SQLite（drift `app_settings` 表）持久化全部关键设置，**替代
/// SharedPreferences**。原因（T0 数据完整性，见 AGENTS.md）：
///   - SharedPreferences 官方文档明确："不保证写入落盘，不得用于关键数据"；
///   - 实测出现过插件 API 不匹配（`NoSuchMethodError: ...Registrar.getAll`）
///     导致 prefs 整体读写失效，模型配置/账号绑定在大退后丢失。
/// SQLite 事务写入有落盘保证，且与他人已验证可靠的历史记录共用同一数据库。
///
/// **兼容迁移**：首次运行时若 `app_settings` 为空而旧 SharedPreferences 有数据，
/// 自动把全部已知 key 迁移进来（老版本用户数据不丢）。
library;

import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../data/daos/app_settings_dao.dart';
import '../data/database.dart';
import 'fault_log_service.dart';

class KeyValueStore {
  KeyValueStore._();
  static final KeyValueStore instance = KeyValueStore._();

  static const String _migratedFlag = '_kv_migrated_from_prefs_v1';

  bool _ready = false;

  /// 需要从旧 SharedPreferences 迁移的全部 key（含完整性快照/腐损留底/故障日志）
  static const List<String> _migrateKeys = [
    AppConfig.keyBackendUrl,
    AppConfig.keyBackendUrlIntranet,
    AppConfig.keyBackendUsePublic,
    AppConfig.keyUserId,
    AppConfig.keyDeviceId,
    AppConfig.keyUsername,
    AppConfig.keyUserApiKey,
    AppConfig.keyAiCombos,
    AppConfig.keyAiCombosPrev,
    AppConfig.keyAiCombosCorrupt,
    AppConfig.keyIntegritySnapshot,
    AppConfig.keyIntegritySnapshotPrev,
    AppConfig.keyThinkTimeoutSeconds,
    AppConfig.keyThemeMode,
    AppConfig.keyFaultLogs,
  ];

  /// 初始化（幂等）：确保表就绪 + 一次性迁移旧 prefs 数据。
  /// 建议在 `main()` 启动时调用一次；各读写方法也会惰性确保。
  ///
  /// 数据完整性（T0，见 AGENTS.md）：迁移**必须可重入且不依赖行数判定**。
  /// 旧实现用 `count == 0 && migrated == null` 判定是否迁移，迁移中途若进程被杀，
  /// 下次启动 count 已非 0 → 永不重试，且标记仍会被置位 → 旧 prefs 数据**永久丢失且无提示**。
  /// 现改为：以 `_migratedFlag` 为唯一完成判据，逐 key 幂等补齐；
  /// 只有**全部 key 搬运成功**才写完成标记，任何异常都保持"未完成"以便下次启动重试，
  /// 并写入 FaultLog 明确上报（绝不静默）。
  Future<void> ensureReady() async {
    if (_ready) return;
    final dao = AppDatabase.instance.appSettingsDao;

    try {
      final migrated = await dao.get(_migratedFlag);
      if (migrated == null) {
        final ok = await _migrateFromPrefs(dao);
        // 仅在完整成功后才置完成标记；失败则保持未完成，下次启动重试。
        if (ok) {
          await dao.set(_migratedFlag, '1');
        }
      }
    } catch (e) {
      // 迁移失败不得静默：上报故障日志，且不写完成标记（下次启动自动重试）。
      FaultLogService.instance.record(
        source: '数据完整性核查',
        code: '存储迁移',
        summary: '旧版设置迁移失败，将在下次启动自动重试',
        detail: '异常：$e\n说明：旧 SharedPreferences 数据尚未搬运完成，'
            '完成标记未写入，下次启动会继续迁移。',
      );
    }
    _ready = true;
  }

  /// 逐 key 幂等搬运旧 prefs 数据。
  ///
  /// - 返回 true 表示本次迁移已完整结束（prefs 可读且全部 key 已落库）；
  /// - 返回 false 表示 prefs 暂不可读（正是本次迁移的起因），下次启动应重试；
  /// - 已存在的 key **绝不覆盖**（避免用旧值盖掉新写入的数据）。
  Future<bool> _migrateFromPrefs(AppSettingsDao dao) async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // prefs 插件不可用（正是迁移的原因）：本次无可搬运数据，下次启动重试。
      return false;
    }
    for (final key in _migrateKeys) {
      // 幂等：SQLite 已有该 key 则跳过，不覆盖新数据。
      if (await dao.get(key) != null) continue;
      final v = prefs.get(key);
      if (v == null) continue;
      final s = v is String ? v : v.toString();
      if (s.isEmpty) continue;
      await dao.set(key, s);
    }
    return true;
  }

  // ---------- 字符串 / 布尔 / 整型 ----------

  Future<String?> getString(String key) async {
    await ensureReady();
    return AppDatabase.instance.appSettingsDao.get(key);
  }

  Future<void> setString(String key, String value) async {
    await ensureReady();
    await AppDatabase.instance.appSettingsDao.set(key, value);
  }

  Future<bool?> getBool(String key) async {
    final v = await getString(key);
    if (v == null) return null;
    return v == 'true' || v == '1';
  }

  Future<void> setBool(String key, bool value) =>
      setString(key, value ? 'true' : 'false');

  Future<int?> getInt(String key) async {
    final v = await getString(key);
    if (v == null) return null;
    return int.tryParse(v);
  }

  Future<void> setInt(String key, int value) => setString(key, '$value');

  Future<void> remove(String key) async {
    await ensureReady();
    await AppDatabase.instance.appSettingsDao.remove(key);
  }

  /// 全部键值（启动核查/调试用）
  Future<Map<String, String>> getAll() async {
    await ensureReady();
    return AppDatabase.instance.appSettingsDao.getAll();
  }
}