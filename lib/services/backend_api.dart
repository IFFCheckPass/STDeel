/// 后端 API 客户端 - 思谛 STDeel
///
/// 用 Dio 封装后端 REST 接口。后端仅负责数据库同步：
///   - 用户注册
///   - 解题记录上传 / 反馈更新
///   - 知识点掌握度 / 薄弱知识点
///   - 标准答案库上传 / 匹配
///   - 文件上传
///
/// URL 约定：[AppConfig.defaultBackendUrl] 与设置页输入的后端 URL 视为「完整 API 根」，
/// 含协议、host 与到 API 根的全部前缀路径（如 `https://api.stdeel.com/api/v1`
/// 或反代路径 `https://snserver.dpdns.org/stapi`）。本类只在其后追加资源名
/// （如 `/solve-records`、`/users/register`），不再硬编码 `/api/v1`，以兼容
/// 任意后端路由结构。
library;

import 'dart:math';

import 'package:dio/dio.dart';

import '../config/app_config.dart';
import '../models/ai_provider.dart' show normalizeBaseUrl;
import 'key_value_store.dart';

class BackendApi {
  BackendApi({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  /// 关键设置的可靠持久化（SQLite，v0.9.9）。
  ///
  /// v0.9.9 起不再使用 SharedPreferences：其官方文档明确"不保证写入落盘、
  /// 不得用于关键数据"，且实测因插件 API 不匹配（NoSuchMethodError）导致
  /// 整体读写失效 → 模型配置/账号绑定丢失。SQLite 事务写入有落盘保证。
  KeyValueStore get _kv => KeyValueStore.instance;

  Future<String?> _get(String key) => _kv.getString(key);
  Future<void> _set(String key, String value) => _kv.setString(key, value);
  Future<bool?> _getBool(String key) => _kv.getBool(key);
  Future<void> _setBool(String key, bool v) => _kv.setBool(key, v);
  Future<int?> _getInt(String key) => _kv.getInt(key);
  Future<void> _setInt(String key, int v) => _kv.setInt(key, v);

  /// 后端 URL：公网 / 内网双通道。
  ///
  /// - 公网：存于 `backend_url`（兼容旧版本字段），默认为 [AppConfig.defaultBackendUrl]
  /// - 内网：存于 `backend_url_intranet`，默认为空；未配置时回退公网
  /// - 内网支持 `http://192.168.x.x:端口/前缀` 这类带协议、内网 IP 与端口号的地址
  ///   （[normalizeBaseUrl] 会保留已有的 http:// 与端口，仅当无协议时才补 https://）
  ///
  /// 实际使用哪套由 [AppConfig.keyBackendUsePublic] 决定（默认公网）。
  ///
  /// 公网地址允许为空（配合仅内网使用的场景）：优先取所选通道，若所选通道为空
  /// 则回退另一通道，两者皆空才回退默认公网地址。
  Future<String> _baseUrl() async {
    // 是否启用公网
    final usePublic = await _getBool(AppConfig.keyBackendUsePublic) ?? true;

    final public = await _get(AppConfig.keyBackendUrl) ?? '';
    final intra = await _get(AppConfig.keyBackendUrlIntranet) ?? '';

    String active;
    if (usePublic) {
      // 公网优先；公网空时回退内网
      active = public.trim().isNotEmpty
          ? public
          : (intra.trim().isNotEmpty ? intra : AppConfig.defaultBackendUrl);
    } else {
      // 内网优先；内网空时回退公网
      active = intra.trim().isNotEmpty
          ? intra
          : (public.trim().isNotEmpty ? public : AppConfig.defaultBackendUrl);
    }

    return normalizeBaseUrl(active);
  }

  /// 读取公网后端 URL（可能为空——允许仅内网场景；不再强加默认值）
  Future<String> getBackendUrlPublic() async {
    final v = await _get(AppConfig.keyBackendUrl);
    if (v == null || v.trim().isEmpty) return '';
    return normalizeBaseUrl(v);
  }

  Future<void> setBackendUrlPublic(String url) async {
    await _set(AppConfig.keyBackendUrl, normalizeBaseUrl(url));
  }

  /// 读取内网后端 URL（可能为空 / 未配置）
  Future<String?> getBackendUrlIntranet() async {
    final v = await _get(AppConfig.keyBackendUrlIntranet);
    if (v == null || v.trim().isEmpty) return null;
    return normalizeBaseUrl(v);
  }

  Future<void> setBackendUrlIntranet(String url) async {
    await _set(AppConfig.keyBackendUrlIntranet, normalizeBaseUrl(url));
  }

  Future<bool> getUsePublicBackend() async =>
      await _getBool(AppConfig.keyBackendUsePublic) ?? true;

  Future<void> setUsePublicBackend(bool usePublic) async {
    await _setBool(AppConfig.keyBackendUsePublic, usePublic);
  }

  Future<String> _userId() async {
    var id = await _get(AppConfig.keyUserId);
    if (id == null) {
      // 首次启动自动注册
      id = await registerUser();
    }
    return id;
  }

  /// 设置新的后端 URL（用于设置页）
  Future<void> setBackendUrl(String url) async {
    await _set(AppConfig.keyBackendUrl, url);
  }

  /// AI 组合列表（JSON 数组持久化）
  Future<String?> getAiCombosJson() => _get(AppConfig.keyAiCombos);

  Future<void> setAiCombosJson(String json) async {
    await _set(AppConfig.keyAiCombos, json);
  }

  /// 通用字符串读写（数据完整性快照/腐损留底用）
  Future<String?> getPrefsString(String key) => _get(key);

  Future<void> setPrefsString(String key, String value) async {
    await _set(key, value);
  }

  Future<int> getThinkTimeoutSeconds() async =>
      await _getInt(AppConfig.keyThinkTimeoutSeconds) ??
      AppConfig.defaultThinkTimeoutSeconds;

  Future<void> setThinkTimeoutSeconds(int seconds) async {
    await _setInt(AppConfig.keyThinkTimeoutSeconds, seconds);
  }

  /// 主题模式（system | light | dark）持久化
  Future<String> getThemeMode() async =>
      await _get(AppConfig.keyThemeMode) ?? 'system';

  Future<void> setThemeMode(String mode) async {
    await _set(AppConfig.keyThemeMode, mode);
  }

  Future<String> getBackendUrl() async => _baseUrl();

  /// POST /users/register
  /// 首次启动自动注册，持久化返回的 user_id
  Future<String> registerUser() async {
    final url = '${await _baseUrl()}/users/register';
    try {
      final resp = await _dio.post<dynamic>(
        url,
        data: {'device_id': await _deviceId(), 'platform': 'android'},
      );
      // 响应体可能为 null / 非 Map，先判型再取 id，避免首次启动崩溃。
      final data = resp.data;
      final id =
          (data is Map ? (data['user_id'] ?? data['id']) : null)?.toString();
      if (id == null || id.isEmpty) {
        throw BackendApiException('用户注册失败：响应缺少 user_id');
      }
      await _set(AppConfig.keyUserId, id);
      return id;
    } on DioException catch (e) {
      throw BackendApiException('用户注册失败: ${e.message}');
    }
  }

  // ==================== 账号绑定（隐藏预埋） ====================
  // 目标：账号不变、数据不变。用户可手动设置 username，若后端存在对应
  // 用户则复用该 user_id；并可将本机 api-key 上传后端实现跨端同步。
  // 后端 api-key 同步接口尚未对接，此功能由 AppConfig.kAccountBindingEnabled
  // 控制（默认关闭隐藏），待适配完成后再开放 UI，避免数据污染。

  /// 读取本地持久化的 username（可能为空）
  Future<String?> getUsername() => _get(AppConfig.keyUsername);

  /// 本地持久化 username
  Future<void> setUsername(String username) async {
    await _set(AppConfig.keyUsername, username.trim());
  }

  /// 读取本地持久化的用户 api-key（用于跨端同步，尚未对接后端）
  Future<String?> getUserApiKey() => _get(AppConfig.keyUserApiKey);

  /// 本地持久化用户 api-key
  Future<void> setUserApiKey(String apiKey) async {
    await _set(AppConfig.keyUserApiKey, apiKey.trim());
  }

  /// 按 username 获取后端 user_id（后端「仅传 username → 按 username 找或创建」）。
  ///
  /// 成功后将 user_id 持久化，后续所有数据都归属该用户。
  /// 返回 true 表示绑定成功；后端未适配 / 网络失败返回 false。
  /// 仅在 [AppConfig.kAccountBindingEnabled] 开启且存在 username 时由内部调用。
  Future<bool> bindUserByUsername(String username) async {
    final u = username.trim();
    if (u.isEmpty) return false;
    final url = '${await _baseUrl()}/users/register';
    try {
      final resp = await _dio.post<dynamic>(
        url,
        data: {'username': u, 'platform': 'android'},
      );
      final data = resp.data;
      final id =
          (data is Map ? (data['user_id'] ?? data['id']) : null)?.toString();
      if (id == null || id.isEmpty) return false;
      await _set(AppConfig.keyUserId, id);
      return true;
    } on DioException {
      return false;
    }
  }

  /// PUT /users/api-key — 把本机配置的 AI api-key 上传账号（跨端同步）
  ///
  /// 后端契约：body `{user_id, api_keys: [{api_key, name?, enabled?}, ...]}`
  /// 全量覆盖该用户所有 key；也兼容纯字符串数组 `["sk-...", ...]`。
  /// [keys] 为对象列表：`{"api_key": "...", "name": "...", "enabled": true}`。
  /// 失败返回 false（不阻塞用户操作），由 UI 提示可稍后重试。
  Future<bool> syncUserApiKeys(List<Map<String, dynamic>> keys) async {
    if (keys.isEmpty) return true;
    final url = '${await _baseUrl()}/users/api-key';
    try {
      await _dio.put<dynamic>(
        url,
        data: {'user_id': await _userId(), 'api_keys': keys},
      );
      return true;
    } on DioException {
      return false;
    }
  }

  /// POST /solve-records — 上传解题记录
  ///
  /// 返回后端为本次上传分配的记录 id 列表（用于写回本地 remoteId，
  /// 使删除 / 反馈等后续操作能命中正确的服务器记录）。
  /// 后端未返回任何 id 时返回空列表，调用方保持原状（不写 remoteId）。
  Future<List<int>> uploadSolveRecord(Map<String, dynamic> payload) async {
    final url = '${await _baseUrl()}/solve-records';
    payload['user_id'] = await _userId();
    try {
      final resp = await _dio.post<dynamic>(url, data: payload);
      return _extractIds(resp.data);
    } on DioException catch (e) {
      throw BackendApiException('上传解题记录失败: ${e.message}');
    }
  }

  /// 收集响应中的记录 id（兼容多种返回形状）。
  ///
  /// 风险点（T0）：旧实现递归收集响应里**所有** `id` 字段（含 `items`/`data` 嵌套、
  /// 乃至无关的 `user.id`），调用方仅比对长度相等就按序写回 `remoteId`。
  /// 后端返回结构稍变就会把**错误的 id 写进本地**，导致后续 PATCH/DELETE 打到
  /// 别人的记录上（数据串号）。
  ///
  /// 现改为：**只取与请求记录一一对应的 id 集合**，按契约优先级依次尝试
  /// 明确的数据容器（`ids` → `data.ids` → `items[].id` → `data.items[].id` →
  /// 顶层数组 → 顶层单 `id`），命中即返回，不再混收其它 `id`。
  List<int> _extractIds(dynamic data) {
    List<int>? fromList(dynamic v) {
      if (v is! List) return null;
      final out = <int>[];
      for (final it in v) {
        if (it is num) {
          out.add(it.toInt());
        } else if (it is Map && it['id'] is num) {
          out.add((it['id'] as num).toInt());
        } else {
          return null; // 形状不符：整体放弃，避免混入错误 id
        }
      }
      return out;
    }

    if (data is! Map) {
      return fromList(data) ?? const <int>[];
    }
    final inner = data['data'];
    // 优先级 1：显式 ids 数组
    final direct = fromList(data['ids']) ?? fromList(inner is Map ? inner['ids'] : null);
    if (direct != null) return direct;
    // 优先级 2：items 容器（仅取 items 内的 id，不碰其它字段）
    final items = fromList(data['items']) ??
        fromList(inner is Map ? inner['items'] : null);
    if (items != null) return items;
    // 优先级 3：data 为数组
    if (inner != null) {
      final fromInner = fromList(inner);
      if (fromInner != null) return fromInner;
    }
    // 优先级 4：单个 id（单条上传）
    final single = data['id'] ?? (inner is Map ? inner['id'] : null);
    if (single is num) return <int>[single.toInt()];
    return const <int>[];
  }

  /// PATCH /solve-records/{id}/feedback
  Future<void> updateFeedback(int recordId, String feedback) async {
    final url = '${await _baseUrl()}/solve-records/$recordId/feedback';
    try {
      await _dio.patch<dynamic>(
        url,
        data: {'feedback': feedback, 'user_id': await _userId()},
      );
    } on DioException catch (e) {
      throw BackendApiException('更新反馈失败: ${e.message}');
    }
  }

  /// DELETE /solve-records/{id} — 本地与服务器同时删除解题记录
  ///
  /// 以后端主键 [remoteId] 删除对应记录；后端未适配或网络失败时返回 false，
  /// 由调用方决定是否仍删除本地（或提示稍后重试）。
  Future<bool> deleteSolveRecord(int remoteId) async {
    if (remoteId <= 0) return true;
    final url = '${await _baseUrl()}/solve-records/$remoteId';
    try {
      await _dio.delete<dynamic>(
        url,
        data: {'user_id': await _userId()},
      );
      return true;
    } on DioException {
      return false;
    }
  }

  /// GET /knowledge/mastery
  Future<List<Map<String, dynamic>>> fetchKnowledgeMastery() async {
    final url = '${await _baseUrl()}/knowledge/mastery';
    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: {'user_id': await _userId()},
      );
      final list = resp.data['items'] as List<dynamic>? ?? [];
      return list.cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw BackendApiException('获取知识点掌握度失败: ${e.message}');
    }
  }

  /// GET /knowledge/weak
  Future<List<Map<String, dynamic>>> fetchWeakKnowledge() async {
    final url = '${await _baseUrl()}/knowledge/weak';
    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: {'user_id': await _userId()},
      );
      final list = resp.data['items'] as List<dynamic>? ?? [];
      return list.cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw BackendApiException('获取薄弱知识点失败: ${e.message}');
    }
  }

  /// GET /solve-records — 下拉后端解题记录（双向同步下行）
  ///
  /// 按 user_id 拉取本机没有的记录：正确作答返回最近 [correctDays] 天，
  /// 错误作答返回最近 [wrongDays] 天。后端暂未适配时抛错，由调用方降级为空。
  Future<List<Map<String, dynamic>>> fetchSolveRecords({
    int correctDays = 30,
    int wrongDays = 90,
  }) async {
    final url = '${await _baseUrl()}/solve-records';
    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: {
          'user_id': await _userId(),
          'correct_days': correctDays,
          'wrong_days': wrongDays,
        },
      );
      final list = resp.data['items'] as List<dynamic>? ?? [];
      return list.cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw BackendApiException('获取解题记录失败: ${e.message}');
    }
  }

  /// POST /solve-records/bulk — 同步 v2 批量 upsert。
  ///
  /// 返回 [BulkUploadResult]（每条输入的 client_ref → 后端 id / 状态）；
  /// 后端尚未实现（404/405）时返回 **null**，由调用方退回逐条上传。
  Future<BulkUploadResult?> bulkUploadSolveRecords({
    required String deviceId,
    required List<Map<String, dynamic>> records,
  }) async {
    final url = '${await _baseUrl()}/solve-records/bulk';
    try {
      final resp = await _dio.post<dynamic>(
        url,
        data: {
          'user_id': await _userId(),
          'device_id': deviceId,
          'records': records,
        },
        options: Options(
          sendTimeout: const Duration(seconds: 60),
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      return BulkUploadResult.fromJson(resp.data);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 404 || code == 405) return null; // 旧后端：不支持 bulk
      throw BackendApiException('批量上传解题记录失败: ${e.message}');
    }
  }

  /// GET /solve-records（同步 v2 扩展：全量 / 增量 / 分页 / 删除列表）。
  ///
  /// 后端未实现 `all` / `updated_since`（返回 400）时返回 **null**，
  /// 由调用方退回旧版窗口拉取。
  Future<SolveRecordPage?> fetchSolveRecordPage({
    bool all = false,
    String? updatedSince,
    int limit = 200,
    String? cursor,
  }) async {
    final url = '${await _baseUrl()}/solve-records';
    try {
      final resp = await _dio.get<dynamic>(
        url,
        queryParameters: {
          'user_id': await _userId(),
          if (all) 'all': 1,
          if (updatedSince != null && updatedSince.isNotEmpty)
            'updated_since': updatedSince,
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          'include_deleted': 1,
        },
        options: Options(receiveTimeout: const Duration(seconds: 60)),
      );
      final data = resp.data;
      if (data is! Map) return null;
      final items = <Map<String, dynamic>>[];
      final rawItems = data['items'];
      if (rawItems is List) {
        for (final it in rawItems) {
          if (it is Map) items.add(Map<String, dynamic>.from(it));
        }
      }
      final deleted = <int>[];
      final rawDeleted = data['deleted'];
      if (rawDeleted is List) {
        for (final d in rawDeleted) {
          if (d is num) deleted.add(d.toInt());
        }
      }
      final next = data['next_cursor']?.toString();
      return SolveRecordPage(
        items: items,
        deletedIds: deleted,
        nextCursor: next == null || next.isEmpty ? null : next,
        serverTime: data['server_time']?.toString(),
      );
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 400 || code == 404 || code == 405) return null;
      throw BackendApiException('获取解题记录失败: ${e.message}');
    }
  }

  /// POST /answer-library — 上传标准答案
  Future<void> uploadAnswer(Map<String, dynamic> payload) async {
    final url = '${await _baseUrl()}/answer-library';
    payload['user_id'] = await _userId();
    try {
      await _dio.post<dynamic>(url, data: payload);
    } on DioException catch (e) {
      throw BackendApiException('上传标准答案失败: ${e.message}');
    }
  }

  /// POST /answer-library/match — 后端 FTS5 匹配
  /// 返回 {hit: bool, similarity: double, answer?: {...}}
  Future<Map<String, dynamic>> matchAnswer({
    required String questionText,
    required String questionHash,
  }) async {
    final url = '${await _baseUrl()}/answer-library/match';
    try {
      final resp = await _dio.post<dynamic>(
        url,
        data: {
          'user_id': await _userId(),
          'question_text': questionText,
          'question_hash': questionHash,
        },
      );
      return Map<String, dynamic>.from(resp.data as Map);
    } on DioException catch (e) {
      throw BackendApiException('后端答案匹配失败: ${e.message}');
    }
  }

  /// POST /files/upload — 上传图片
  Future<String> uploadImage(String localPath) async {
    final url = '${await _baseUrl()}/files/upload';
    final form = FormData.fromMap({
      'user_id': await _userId(),
      'file': await MultipartFile.fromFile(localPath),
    });
    try {
      final resp = await _dio.post<dynamic>(url, data: form);
      return (resp.data['url'] ?? resp.data['file_url']).toString();
    } on DioException catch (e) {
      throw BackendApiException('图片上传失败: ${e.message}');
    }
  }

  /// 连通性测试（设置页用）
  ///
  /// 访问后端根 host 的 `/healthz`（而非 API 前缀下的 healthz），
  /// 用于判断「网络可达 + HTTP 服务存活」，与具体 API 路由结构无关。
  /// 任何 2xx/3xx/4xx 响应都视为可达（说明 HTTP 服务起来了），
  /// 仅网络错误或 5xx 视为不通。
  Future<bool> ping() async {
    try {
      final base = await _baseUrl();
      final uri = Uri.tryParse(base);
      // 解析失败或无 host：直接访问 baseUrl 本身探测
      final pingUrl = (uri == null || uri.host.isEmpty)
          ? '$base/healthz'
          : '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}/healthz';
      final resp = await _dio.get<dynamic>(
        pingUrl,
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
      final code = resp.statusCode ?? 0;
      return code >= 200 && code < 500;
    } catch (_) {
      return false;
    }
  }

  /// 对外暴露稳定设备标识（同步 v2 的 `client_ref` 前缀）
  Future<String> getDeviceId() => _deviceId();

  /// 上次成功同步的服务端时间（增量拉取 `updated_since`）
  Future<String?> getLastSyncAt() => _get(AppConfig.keyLastSyncAt);

  Future<void> setLastSyncAt(String iso) async {
    await _set(AppConfig.keyLastSyncAt, iso);
  }

  /// 稳定设备标识（UUID，本地持久化）
  ///
  /// 后端注册接口按 device_id 复用用户：同一 device_id 首次注册后，
  /// 之后再注册会返回同一个 user_id。因此该值必须在卸载重装间保持稳定，
  /// 否则会反复创建新用户。首次调用生成 UUID v4 并持久化，之后始终复用。
  Future<String> _deviceId() async {
    var id = await _get(AppConfig.keyDeviceId);
    if (id == null || id.isEmpty) {
      id = _generateUuid4();
      await _set(AppConfig.keyDeviceId, id);
    }
    return id;
  }

  /// 生成 UUID v4（纯 Dart，Random.secure 保证随机性）
  String _generateUuid4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0F) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3F) | 0x80; // variant 10
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

/// 批量上传中单条结果
class BulkUploadItem {
  const BulkUploadItem({
    required this.clientRef,
    required this.id,
    required this.status,
  });

  final String clientRef;
  final int id;

  /// inserted | updated | duplicated
  final String status;
}

/// 批量上传结果
class BulkUploadResult {
  const BulkUploadResult({required this.items, required this.failedRefs});

  final List<BulkUploadItem> items;

  /// 后端逐条失败（字段非法等）的 client_ref
  final List<String> failedRefs;

  factory BulkUploadResult.fromJson(dynamic data) {
    final items = <BulkUploadItem>[];
    final failed = <String>[];
    if (data is Map) {
      final rawItems = data['items'];
      if (rawItems is List) {
        for (final it in rawItems) {
          if (it is! Map) continue;
          final ref = it['client_ref']?.toString() ?? '';
          final id = (it['id'] as num?)?.toInt() ?? 0;
          if (ref.isEmpty || id <= 0) continue;
          items.add(BulkUploadItem(
            clientRef: ref,
            id: id,
            status: it['status']?.toString() ?? '',
          ));
        }
      }
      final rawFailed = data['failed'];
      if (rawFailed is List) {
        for (final f in rawFailed) {
          if (f is Map) failed.add(f['client_ref']?.toString() ?? '');
        }
      }
    }
    return BulkUploadResult(items: items, failedRefs: failed);
  }
}

/// 下拉分页结果（同步 v2）
class SolveRecordPage {
  const SolveRecordPage({
    required this.items,
    required this.deletedIds,
    this.nextCursor,
    this.serverTime,
  });

  final List<Map<String, dynamic>> items;
  final List<int> deletedIds;
  final String? nextCursor;

  /// 服务端时间，作为下次增量拉取的 `updated_since`
  final String? serverTime;
}

class BackendApiException implements Exception {
  const BackendApiException(this.message);
  final String message;

  @override
  String toString() => 'BackendApiException: $message';
}
