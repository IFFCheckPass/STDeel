/// 设置状态管理 - 思谛 STDeel
///
/// 管理：
///   - AI 供应商与模型配置（`List<AiProvider>`，JSON 持久化；供应商→多模型，两阶段启停/排序）
///   - think 检测超时阈值
///   - 后端 URL 与连通性测试
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../config/ai_config.dart';
import '../config/app_config.dart';
import '../data/database.dart';
import '../models/ai_provider.dart';
import '../services/backend_api.dart';
import '../services/data_integrity_service.dart';
import '../services/fault_log_service.dart';

class SettingsProvider extends ChangeNotifier {
  SettingsProvider({required BackendApi backendApi}) : _api = backendApi;

  final BackendApi _api;

  String _publicUrl = AppConfig.defaultBackendUrl;
  String _intranetUrl = '';
  bool _usePublic = true;
  List<AiProvider> _providers = [];
  int _thinkTimeout = AppConfig.defaultThinkTimeoutSeconds;
  bool _pinging = false;
  bool _pingOk = false;
  bool _loaded = false;
  ThemeMode _themeMode = ThemeMode.system;
  // 账号绑定（默认隐藏）
  String? _username;

  /// 当前使用的后端 URL（按所选通道返回）
  String get backendUrl => _usePublic
      ? _publicUrl
      : (_intranetUrl.trim().isEmpty ? _publicUrl : _intranetUrl);
  String get backendUrlPublic => _publicUrl;
  String get backendUrlIntranet => _intranetUrl;
  bool get usePublicBackend => _usePublic;
  List<AiProvider> get providers => List.unmodifiable(_providers);
  int get thinkTimeout => _thinkTimeout;
  bool get pinging => _pinging;
  bool get pingOk => _pingOk;
  bool get loaded => _loaded;
  String? get username => _username;
  ThemeMode get themeMode => _themeMode;

  int get availableModelCount {
    var n = 0;
    for (final p in _providers) {
      for (final m in p.models) {
        if (m.solveEnabled && p.isComplete) n++;
      }
    }
    return n;
  }

  Future<void> load() async {
    _publicUrl = await _api.getBackendUrlPublic();
    _intranetUrl = await _api.getBackendUrlIntranet() ?? '';
    _usePublic = await _api.getUsePublicBackend();
    _thinkTimeout = await _api.getThinkTimeoutSeconds();
    _username = await _api.getUsername();
    _themeMode = _parseThemeMode(await _api.getThemeMode());
    final raw = await _api.getAiCombosJson();
    _providers = _parseProvidersRaw(raw);
    _loaded = true;
    notifyListeners();
    if (_username != null && _username!.isNotEmpty) {
      unawaited(syncAccountApiKeys());
    }
    // 数据完整性强制核查（每次启动必须执行，见 AGENTS.md「数据完整性强制规则」）：
    // 快照关键数据 → SQLite/模型配置/账号核查 → 自愈（账号重绑等）。
    // fire-and-forget：核查不阻塞首屏，结果写 FaultLog 供设置页查看。
    unawaited(
      DataIntegrityService(db: AppDatabase.instance, api: _api).run(),
    );
  }

  /// 解析模型配置原始 JSON（启动与启动核查共用）。
  ///
  /// 数据完整性强制规则（T0）：**绝不静默重置**。
  /// - 可识别（新 provider 结构 / 旧 AiCombo 结构 / 任意可抠出的模型信息）→ 恢复；
  /// - 无法识别 → 把原始 JSON 留底到 [AppConfig.keyAiCombosCorrupt] 供找回，
  ///   然后才用默认模板跑（仅内存层，不覆盖原 raw）。
  List<AiProvider> _parseProvidersRaw(String? raw) {
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List && decoded.isNotEmpty) {
          // 新结构：List<AiProvider>
          if (decoded.every((e) =>
              e is Map &&
              e.containsKey('baseUrl') &&
              e.containsKey('models'))) {
            return decoded
                .map((e) => AiProvider.fromJson(e as Map<String, dynamic>))
                .toList();
          }
          // 旧结构：List<AiCombo> → 迁移为单模型供应商
          if (decoded.first is Map &&
              (decoded.first as Map).containsKey('modelId')) {
            return _migrateFromCombos(decoded.cast<Map>());
          }
          // 无法识别的列表：尝试 salvage，失败则留底
          final salvaged = _salvageProviders(decoded);
          if (salvaged.isNotEmpty) return salvaged;
        } else if (decoded is Map) {
          // 单对象包裹（如 {"providers": [...]}）也尝试 salvage
          final salvaged = _salvageProviders(decoded);
          if (salvaged.isNotEmpty) return salvaged;
        }
        _snapshotCorrupt(raw, '无法识别的结构');
      } catch (e) {
        _snapshotCorrupt(raw, '解析异常: $e');
      }
    }
    return defaultAiProviders();
  }

  /// 从任意形状的 JSON 里尽力抠出模型/供应商信息（数据 salvage）。
  List<AiProvider> _salvageProviders(dynamic decoded) {
    final out = <AiProvider>[];
    try {
      final List items;
      if (decoded is List) {
        items = decoded;
      } else if (decoded is Map) {
        items = (decoded['providers'] ??
                decoded['ai_providers'] ??
                decoded['models'] ??
                const []) as List;
      } else {
        return out;
      }
      for (final e in items) {
        if (e is! Map) continue;
        // provider 形状：含 models
        if (e.containsKey('models')) {
          out.add(AiProvider.fromJson(Map<String, dynamic>.from(e)));
          continue;
        }
        // 旧 AiCombo 形状：modelId + baseUrl
        if (e.containsKey('modelId') || e.containsKey('baseUrl')) {
          out.addAll(_migrateFromCombos([e]));
        }
      }
    } catch (_) {}
    return out;
  }

  /// 腐损原始 JSON 留底（不覆盖已有留底，保留最早一份）
  ///
  /// 留底是 T0 规则要求的"最后一道找回手段"：留底或故障日志任一写入失败，
  /// 都必须让用户可见（写 FaultLog + 记录到内存兜底），不得整体静默。
  Future<void> _snapshotCorrupt(String raw, String reason) async {
    // 故障日志先写（内存 + 持久化），确保即使留底失败用户也能在设置页看到。
    FaultLogService.instance.record(
      source: '数据完整性核查',
      code: '配置',
      summary: '模型配置 JSON 无法识别，已留底待找回',
      detail: '原因：$reason\n原始内容前 500 字符：\n'
          '${raw.length > 500 ? '${raw.substring(0, 500)}…' : raw}',
    );
    try {
      final existing = await _api.getPrefsString(AppConfig.keyAiCombosCorrupt);
      if (existing == null || existing.isEmpty) {
        await _api.setPrefsString(AppConfig.keyAiCombosCorrupt, raw);
      }
    } catch (e) {
      // 留底本身失败：必须显式上报，绝不静默（否则原始配置无法找回）。
      FaultLogService.instance.record(
        source: '数据完整性核查',
        code: '留底失败',
        summary: '模型配置留底写入失败，原始配置可能无法找回',
        detail: '异常：$e\n原因：$reason\n请立即导出备份或联系开发者处理。',
      );
    }
  }

  /// 迁移旧版扁平组合（AiCombo）为「单模型供应商」
  /// 每个旧组合 ≈ 一个供应商（含一个模型，继承其多模态与启用）。
  List<AiProvider> _migrateFromCombos(List<Map> combos) {
    return combos.map((c) {
      final modelId = c['modelId'] as String? ?? '';
      final multimodal = c['multimodal'] as bool? ?? false;
      final enabled = c['enabled'] as bool? ?? true;
      final mid =
          'm-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
      return AiProvider(
        id: c['id'] as String? ?? 'p-${mid}',
        name: c['name'] as String? ?? '未命名供应商',
        baseUrl: c['baseUrl'] as String? ?? '',
        apiKey: c['apiKey'] as String? ?? '',
        models: [
          AiModel(
            id: mid,
            name: c['name'] as String? ?? '模型',
            modelId: modelId,
            multimodal: multimodal,
            splitEnabled: multimodal && enabled,
            splitOrder: 0,
            solveEnabled: enabled,
            solveOrder: 0,
          ),
        ],
      );
    }).toList();
  }

  Future<void> _persist() async {
    // 数据完整性防呆（T0）：覆盖写之前必须把当前已持久化的原始 JSON 留底，
    // 任何误覆盖（导入异常/默认模板覆盖）都可从 prev 找回。
    // 留底失败**必须中止写入并上报**——旧实现仅注释"不阻塞写入"就继续覆盖，
    // 会让 prev 停留在更旧的值，误覆盖后无法找回最近一份配置。
    try {
      final current = await _api.getAiCombosJson();
      if (current != null && current.isNotEmpty) {
        await _api.setPrefsString(AppConfig.keyAiCombosPrev, current);
      }
    } catch (e) {
      FaultLogService.instance.record(
        source: '数据完整性核查',
        code: '留底失败',
        summary: '保存模型配置失败：上一份配置留底未成功，已中止覆盖',
        detail: '异常：$e\n为避免丢失可回溯的上一份配置，本次保存已中止。'
            '请重试；若持续失败请先导出备份。',
      );
      rethrow; // 中止覆盖，让 UI 明确提示保存失败
    }
    await _api.setAiCombosJson(
      jsonEncode(_providers.map((p) => p.toJson()).toList()),
    );
    // 已绑定账号时，配置变更后立刻把最新 Key 同步到后端（失败静默，不影响本地）
    if (_username != null && _username!.isNotEmpty) {
      unawaited(syncAccountApiKeys());
    }
  }

  // ---------- 供应商 / 模型管理 ----------

  Future<void> saveProvider(AiProvider provider) async {
    final idx = _providers.indexWhere((p) => p.id == provider.id);
    if (idx >= 0) {
      _providers[idx] = provider;
    } else {
      _providers.add(provider);
    }
    await _persist();
    notifyListeners();
  }

  Future<void> deleteProvider(String id) async {
    _providers.removeWhere((p) => p.id == id);
    await _persist();
    notifyListeners();
  }

  Future<void> replaceAllProviders(List<AiProvider> providers) async {
    _providers = List.of(providers);
    await _persist();
    notifyListeners();
  }

  Future<void> saveModel(String providerId, AiModel model) async {
    final p = _providers.firstWhere((x) => x.id == providerId,
        orElse: () => throw StateError('供应商不存在'));
    final idx = p.models.indexWhere((m) => m.id == model.id);
    if (idx >= 0) {
      p.models[idx] = model;
    } else {
      p.models.add(model);
    }
    await _persist();
    notifyListeners();
  }

  Future<void> deleteModel(String providerId, String modelId) async {
    final p = _providers.firstWhere((x) => x.id == providerId,
        orElse: () => throw StateError('供应商不存在'));
    p.models.removeWhere((m) => m.id == modelId);
    await _persist();
    notifyListeners();
  }

  /// 拖动调整模型调用顺序（跨全部供应商的全局唯一顺序）。
  ///
  /// 注意：必须与 UI 端的收集/排序规则完全一致（按 solveOrder，再按供应商名），
  /// 且把新顺序一次性写回 `_providers`（过去的实现只改了副本列表导致排序失效）。
  Future<void> reorderModels(int oldIndex, int newIndex) async {
    final all = <(AiProvider, AiModel)>[];
    for (final p in _providers) {
      for (final m in p.models) {
        all.add((p, m));
      }
    }
    all.sort((a, b) {
      final c = a.$2.solveOrder.compareTo(b.$2.solveOrder);
      if (c != 0) return c;
      return a.$1.name.compareTo(b.$1.name);
    });
    if (all.isEmpty) return;
    var currentIdx = oldIndex.clamp(0, all.length - 1);
    var ni = newIndex.clamp(0, all.length);
    final item = all.removeAt(currentIdx);
    all.insert(ni, item);
    // 写回全局唯一序号，并同步到 _providers 的每个元素（副本不可见）
    for (var i = 0; i < all.length; i++) {
      final tgtProvider = all[i].$1;
      final mIdx = tgtProvider.models.indexWhere((m) => m.id == all[i].$2.id);
      if (mIdx < 0) continue;
      tgtProvider.models[mIdx] =
          tgtProvider.models[mIdx].copyWith(solveOrder: i);
    }
    await _persist();
    notifyListeners();
  }

  /// 切换某模型是否参与解题调用
  Future<void> toggleModelEnabled(String providerId, String modelId) async {
    final p = _providers.firstWhere((x) => x.id == providerId,
        orElse: () => throw StateError('供应商不存在'));
    final mIdx = p.models.indexWhere((m) => m.id == modelId);
    if (mIdx < 0) return;
    p.models[mIdx] =
        p.models[mIdx].copyWith(solveEnabled: !p.models[mIdx].solveEnabled);
    await _persist();
    notifyListeners();
  }

  // ---------- 调用链生成 ----------

  /// 模型调用链：所有已启用且信息完整的模型，按 solveOrder 全局排序，
  /// 再做 v0.8 式稳定分区：多模态在前、非多模态在后（各组内保持全局顺序）。
  ///
  /// 解题为整图直答（带原图）：必须优先由多模态模型读取。若纯文本模型排在
  /// 链首，它读不到图片会回复"无法读到图片"并按系统提示词包成 JSON，
  /// 被 Failover 当作成功结果展示（v0.9.6 回归，已修复）。
  List<AiModelConfig> buildModelChain() {
    final list = <(AiModel, AiProvider)>[];
    for (final p in _providers) {
      for (final m in p.models) {
        if (m.solveEnabled && m.hasModelId && p.isComplete) {
          list.add((m, p));
        }
      }
    }
    list.sort((a, b) {
      final c = a.$1.solveOrder.compareTo(b.$1.solveOrder);
      if (c != 0) return c;
      return a.$2.name.compareTo(b.$2.name);
    });
    // v0.8 稳定分区：multimodal 在前（Dart sort 非稳定，用分区保持组内全局序）
    final multi = list.where((e) => e.$1.multimodal).toList(growable: false);
    final plain = list.where((e) => !e.$1.multimodal).toList(growable: false);
    return [...multi, ...plain]
        .map((e) => e.$1.toModelConfig(
            providerName: e.$2.name,
            baseUrl: e.$2.baseUrl,
            apiKey: e.$2.apiKey))
        .toList();
  }

  // ---------- 通用设置 ----------

  Future<void> setBackendUrl(String url) async {
    final normalized = _normalize(url);
    if (_usePublic) {
      _publicUrl = normalized;
      await _api.setBackendUrlPublic(_publicUrl);
    } else {
      _intranetUrl = normalized;
      await _api.setBackendUrlIntranet(_intranetUrl);
    }
    notifyListeners();
  }

  Future<void> setBackendUrlPublic(String url) async {
    _publicUrl = _normalize(url);
    await _api.setBackendUrlPublic(_publicUrl);
    notifyListeners();
  }

  Future<void> setBackendUrlIntranet(String url) async {
    final v = url.trim();
    _intranetUrl = v.isEmpty ? '' : _normalize(v);
    await _api.setBackendUrlIntranet(_intranetUrl);
    notifyListeners();
  }

  Future<void> setUsePublicBackend(bool usePublic) async {
    _usePublic = usePublic;
    await _api.setUsePublicBackend(usePublic);
    notifyListeners();
  }

  String _normalize(String url) {
    final t = url.trim();
    if (t.isEmpty) return t;
    var u = t;
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  Future<void> setThinkTimeout(int seconds) async {
    _thinkTimeout = seconds.clamp(5, 300);
    await _api.setThinkTimeoutSeconds(_thinkTimeout);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await _api.setThemeMode(_themeModeName(mode));
    notifyListeners();
  }

  String _themeModeName(ThemeMode mode) => switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      };

  ThemeMode _parseThemeMode(String s) => switch (s) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  Future<void> ping() async {
    _pinging = true;
    _pingOk = false;
    notifyListeners();
    try {
      _pingOk = await _api.ping();
    } catch (_) {
      _pingOk = false;
    } finally {
      _pinging = false;
      notifyListeners();
    }
  }

  // ---------- 账号绑定（隐藏预埋） ----------

  /// 把本机已配置的 AI Key 全量同步到后端账号。
  ///
  /// - 未绑定账号 / 没有可用 Key：返回 true（仅本地保存，无需上云）；
  /// - 返回 false 表示后端写入失败（UI 可提示稍后重试）。
  Future<bool> syncAccountApiKeys() async {
    final u = _username;
    if (u == null || u.isEmpty) return true;
    final keys = <Map<String, dynamic>>[];
    for (final p in _providers) {
      if (p.isComplete && p.apiKey.trim().isNotEmpty) {
        keys.add({'api_key': p.apiKey.trim(), 'name': p.name, 'enabled': true});
      }
    }
    if (keys.isEmpty) return true;
    return _api.syncUserApiKeys(keys);
  }

  Future<bool> setUsername(String username) async {
    final u = username.trim();
    _username = u;
    await _api.setUsername(u);
    notifyListeners();
    if (u.isNotEmpty && AppConfig.kAccountBindingEnabled) {
      final ok = await _api.bindUserByUsername(u);
      // 绑定成功后立刻上传 Key，避免"绑定了账号但从未重启 → Key 永远没上云"
      if (ok) unawaited(syncAccountApiKeys());
      return ok;
    }
    return true;
  }
}