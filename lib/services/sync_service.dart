/// 数据同步服务 - 思谛 STDeel
///
/// 上行同步（前端→后端）：
///   - 解题完成后异步上传记录（不阻塞 UI）
///   - 用户点击"正确/错误"后异步更新后端统计
///   - 标准答案上传后同步至后端
///   - 离线时 drift 本地缓存，联网后批量同步
///
/// 下行同步（后端→前端）：
///   - 应用启动时拉取最新标准答案库更新本地 drift 缓存
///   - 知识点统计数据按需拉取
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/database.dart';
import '../models/solve_result.dart';
import '../utils/sync_keys.dart';
import 'backend_api.dart';
import 'fault_log_service.dart';

/// 一次手动同步的结果统计，用于设置页展示。
///
/// 同步 v2：每次手动同步都会**全量上行**本地记录，后端去重后返回 id 映射，
/// 再按增量/全量下行。
class SyncResult {
  const SyncResult({
    this.uploaded = 0,
    this.uploadFailed = 0,
    this.pulled = 0,
    this.inserted = 0,
    this.updated = 0,
    this.duplicated = 0,
    this.legacyUploaded = 0,
    this.deleted = 0,
  });

  /// 本地上行成功的记录数
  final int uploaded;

  /// 本地上行失败的记录数
  final int uploadFailed;

  /// 从后端下拉并写回本地（新增或更新）的记录数
  final int pulled;

  /// 上行结果拆分：后端新建 / 更新 / 跨设备命中重复
  final int inserted;
  final int updated;
  final int duplicated;

  /// 旧后端逐条兜底上传成功的条数。
  /// 形态 B 响应不带 inserted/updated/duplicated，无法细分，单独统计以免口径失真。
  final int legacyUploaded;

  /// 下行时按服务端 deleted 列表删除的本地记录数
  final int deleted;

  bool get hasFailure => uploadFailed > 0;
  int get totalUploaded => uploaded + uploadFailed;

  @override
  String toString() {
    final buf = StringBuffer('上传成功 $uploaded 条');
    if (legacyUploaded > 0) {
      // 兜底路径无法区分新建/更新/重复，如实说明，不混入细分统计。
      buf.write('（其中 $legacyUploaded 条走旧接口兜底，未细分）');
    }
    if (inserted > 0 || updated > 0 || duplicated > 0) {
      buf.write('（新建 $inserted、更新 $updated、重复 $duplicated）');
    }
    if (uploadFailed > 0) buf.write('，失败 $uploadFailed 条');
    buf.write('，回写 $pulled 条');
    if (deleted > 0) buf.write('（删除 $deleted 条）');
    return buf.toString();
  }
}

class SyncService {
  SyncService({
    required AppDatabase database,
    required BackendApi backendApi,
  })  : _db = database,
        _api = backendApi;

  final AppDatabase _db;
  final BackendApi _api;

  /// 解题完成后异步上传（不阻塞 UI）
  Future<void> uploadSolveResult(
    SolveResult result, {
    List<int>? recordIds,
  }) async {
    try {
      // 题目状态必须随记录上传（action_type / user_feedback），否则后端只能
      // 存成默认值，下拉同步时会把用户已标记的正确/错误/部分错误清空。
      // 状态取自刚落库的本地记录（[recordIds] 与 questions 一一对应）。
      final questions = <Map<String, dynamic>>[];
      DateTime? solvedAt;
      for (var i = 0; i < result.questions.length; i++) {
        final q = result.questions[i];
        final json = q.toJson();
        final recordId =
            (recordIds != null && i < recordIds.length) ? recordIds[i] : null;
        final rec =
            recordId == null ? null : await _db.solveRecordDao.getById(recordId);
        json['action_type'] = rec?.actionType ?? 'solve';
        json['user_feedback'] = rec?.userFeedback ?? 'none';
        if (rec != null) {
          // 知识点与解题时间以本地落库记录为准（后端组卷依赖这两项）：
          // 缺了它们会导致云端 knowledge_points 全空、created_at 全部挤在接收时刻。
          json['knowledge_points'] = _decodeKp(rec.knowledgePoints);
          final at = rec.createdAt;
          json['created_at'] = at.toUtc().toIso8601String();
          solvedAt ??= at;
        }
        questions.add(json);
      }
      final payload = <String, dynamic>{
        'ai_model': result.aiModel,
        'latency_ms': result.latencyMs,
        'tokens_used': result.tokensUsed,
        'source': result.source,
        'image_path': result.imagePath,
        // 顶层也带一份解题时间，兼容后端只读顶层 created_at 的实现
        'created_at':
            (solvedAt ?? DateTime.now()).toUtc().toIso8601String(),
        'questions': questions,
      };
      final ids = await _api.uploadSolveRecord(payload);
      if (recordIds != null) {
        // 后端按顺序返回与本次上传一一对应的 id 时才写回 remoteId 并标记
        // 已同步；否则保持未同步（synced=false），由后续手动同步的全量上行
        // 补传——若在无 remoteId 时强行 markSynced，反馈/删除将永久失效。
        if (ids.length == recordIds.length) {
          for (var i = 0; i < recordIds.length; i++) {
            await _db.solveRecordDao.setRemoteId(recordIds[i], ids[i]);
          }
          for (final id in recordIds) {
            await _db.solveRecordDao.markSynced(id);
          }
        }
      }
    } catch (e) {
      // 不得静默：本地记录已落库不会丢，但云端缺失必须让用户可见。
      // 记录故障日志（可在设置页「故障记录」查看），下次手动同步可补传。
      FaultLogService.instance.record(
        source: '后端同步 · 解题上传',
        code: '上传',
        summary: '解题记录上传失败，已保留本地待手动同步补传',
        detail: '异常：$e\n本次解题共 ${result.questions.length} 题，'
            '本地已落库；联网后可在设置页手动同步补传。',
      );
    }
  }

  /// 反馈更新（"正确/错误"按钮）。
  ///
  /// 必须使用后端主键 [remoteId] 命中服务器记录；本地尚未拿到 remoteId
  /// （未同步或后端未返回 id）时跳过 PATCH——反馈字段已在本地更新，
  /// 会随手动同步的全量上行一并带过去。
  Future<void> uploadFeedback(int recordId, String feedback) async {
    try {
      final rec = await _db.solveRecordDao.getById(recordId);
      final remoteId = rec?.remoteId ?? 0;
      if (remoteId <= 0) return;
      await _api.updateFeedback(remoteId, feedback);
      // PATCH 成功即视为该条记录已同步，避免无谓整条重传。
      await _db.solveRecordDao.markSynced(recordId);
    } catch (e) {
      // 不得静默：反馈已写本地，但云端未更新，必须让用户可见。
      FaultLogService.instance.record(
        source: '后端同步 · 反馈',
        code: '反馈',
        summary: '题目状态同步失败，本地已保存，云端待手动同步补传',
        detail: '异常：$e\n记录 id=$recordId，反馈=$feedback。'
            '手动同步会通过全量上行把最新状态带回云端。',
      );
    }
  }

  /// 上传标准答案 → 同步至后端 + 写本地 drift
  ///
  /// [paperId]/[questionNo] 为答案册卷次归属（可空）；"无题干条目"
  /// （questionText 为空）仅写本地，不上传后端（后端契约尚未支持卷次）。
  Future<void> uploadAnswer({
    required String questionText,
    required String questionHash,
    required String answer,
    String solution = '',
    List<String> knowledgePoints = const [],
    String subject = '未分类',
    int? paperId,
    int? questionNo,
  }) async {
    final hasQuestion = questionText.trim().isNotEmpty;
    if (hasQuestion) {
      try {
        await _api.uploadAnswer({
          'question_text': questionText,
          'question_hash': questionHash,
          'answer': answer,
          'solution': solution,
          'knowledge_points': knowledgePoints,
          'subject': subject,
        });
      } catch (e) {
        // 不得静默：答案库条目已写本地，但云端缺失。
        FaultLogService.instance.record(
          source: '后端同步 · 答案库',
          code: '上传',
          summary: '标准答案上传失败，本地已保存，云端待重新上传',
          detail: '异常：$e\n题干哈希=$questionHash。',
        );
      }
    }
    await _db.answerLibraryDao.insert(
      AnswerLibraryCompanion.insert(
        questionText: Value(questionText),
        questionHash: Value(questionHash),
        paperId: Value(paperId),
        questionNo: Value(questionNo),
        answer: answer,
        solution: Value(solution),
        knowledgePoints: Value(jsonEncode(knowledgePoints)),
        subject: Value(subject),
        source: const Value('local'),
      ),
    );
  }

  /// 拉取后端答案库更新本地缓存。
  ///
  /// **当前未实现，且不在同步链路中调用**（`syncAll` 不含答案库下行）。
  /// 后端契约（docs/backend_requirements.md）尚未提供 `GET /answer-library`，
  /// 因此答案库目前**仅上行、仅本地**：重装后需重新导入答案册。
  /// 待后端补齐接口后，须用 [AnswerLibraryDao.mergeAll] 做增量合并，
  /// **严禁**使用删表重建（旧 `replaceAll` 已移除），以免丢失本地卷次归属。
  Future<void> pullAnswerLibrary() async {
    // 保持空实现：未接入后端接口，不得臆造请求。
  }

  /// 拉取知识点掌握度 → 写入本地 drift
  ///
  /// 口径：知识点反映**最终状态**，因此后端下发的计数必须用**绝对值覆盖**
  /// （[KnowledgeDao.importAbsolute]），不能用增量 `upsert` 累加——
  /// 否则每次同步都会在本地已有计数上再累加一次，统计持续虚高。
  Future<void> pullKnowledgeMastery() async {
    try {
      final rows = await _api.fetchKnowledgeMastery();
      for (final row in rows) {
        await _db.knowledgeDao.importAbsolute(
          knowledgePoint: row['knowledge_point'].toString(),
          subject: (row['subject'] ?? '未分类').toString(),
          correctCount: (row['correct_count'] as num?)?.toInt() ?? 0,
          wrongCount: (row['wrong_count'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (e) {
      FaultLogService.instance.record(
        source: '后端同步 · 知识点',
        code: '拉取',
        summary: '知识点掌握度拉取失败，保留本地统计',
        detail: '异常：$e',
      );
    }
  }

  /// 拉取薄弱知识点（按需）
  Future<List<Map<String, dynamic>>> pullWeakKnowledge() async {
    try {
      return await _api.fetchWeakKnowledge();
    } catch (e) {
      FaultLogService.instance.record(
        source: '后端同步 · 薄弱点',
        code: '拉取',
        summary: '薄弱知识点拉取失败，返回空列表',
        detail: '异常：$e',
      );
      return const [];
    }
  }

  /// 单批上传条数（后端建议 ≤100）
  static const int _pushBatchSize = 100;

  /// 同步 v2：**全量上行**本地记录（分批 bulk；旧后端自动退化为逐条）。
  ///
  /// 目的：后端清库 / 换机后，手动同步仍能把本地数据完整回传。
  /// 后端按 `(user_id, client_ref)` → `(user_id, content_key)` upsert 并返回
  /// 真实 id，客户端写回 `remoteId`（旧 id 全部失效也不会重复落库）。
  Future<
      ({
        int uploaded,
        int failed,
        int inserted,
        int updated,
        int duplicated,
        int legacyUploaded,
      })> pushAllRecords() async {
    final all = await _db.solveRecordDao.getAll();
    if (all.isEmpty) {
      return (
        uploaded: 0,
        failed: 0,
        inserted: 0,
        updated: 0,
        duplicated: 0,
        legacyUploaded: 0,
      );
    }
    final deviceId = await _api.getDeviceId();
    var uploaded = 0,
        failed = 0,
        inserted = 0,
        updated = 0,
        duplicated = 0,
        legacyUploaded = 0;

    for (var start = 0; start < all.length; start += _pushBatchSize) {
      final end = start + _pushBatchSize <= all.length
          ? start + _pushBatchSize
          : all.length;
      final slice = all.sublist(start, end);
      final byRef = <String, SolveRecordEntity>{};
      final payload = <Map<String, dynamic>>[];
      for (final r in slice) {
        final ref = clientRefFor(deviceId: deviceId, localId: r.id);
        byRef[ref] = r;
        payload.add({
          'client_ref': ref,
          'content_key': contentKeyFor(
            questionText: r.questionText,
            createdAt: r.createdAt,
          ),
          ..._recordFields(r),
        });
      }

      BulkUploadResult? bulk;
      try {
        bulk = await _api.bulkUploadSolveRecords(
          deviceId: deviceId,
          records: payload,
        );
      } catch (_) {
        bulk = null; // 网络/接口异常 → 本批走逐条兜底
      }

      if (bulk != null) {
        final matched = <int>{};
        for (final item in bulk.items) {
          final r = byRef[item.clientRef];
          if (r == null || matched.contains(r.id)) continue;
          matched.add(r.id);
          await _db.solveRecordDao.setRemoteId(r.id, item.id);
          await _db.solveRecordDao.markSynced(r.id);
          uploaded++;
          if (item.status == 'inserted') {
            inserted++;
          } else if (item.status == 'duplicated') {
            duplicated++;
          } else {
            updated++;
          }
        }
        for (final r in slice) {
          if (matched.contains(r.id)) continue;
          failed++;
          await _db.solveRecordDao.markUnsynced(r.id);
        }
        continue;
      }

      // 旧后端兜底：逐条形态 B 全量上传（慢，但保证可用）
      // 形态 B 的响应只带 id、不带 inserted/updated/duplicated 状态，
      // 因此无法区分新建/更新/重复——单独计入 legacyUploaded，
      // 绝不混入 inserted/updated/duplicated 造成统计口径失真。
      for (final r in slice) {
        try {
          final ids = await _api.uploadSolveRecord(_recordFields(r));
          if (ids.length != 1) {
            failed++;
            await _db.solveRecordDao.markUnsynced(r.id);
            continue;
          }
          await _db.solveRecordDao.setRemoteId(r.id, ids.first);
          await _db.solveRecordDao.markSynced(r.id);
          uploaded++;
          legacyUploaded++;
        } catch (_) {
          failed++;
          await _db.solveRecordDao.markUnsynced(r.id);
        }
      }
    }

    return (
      uploaded: uploaded,
      failed: failed,
      inserted: inserted,
      updated: updated,
      duplicated: duplicated,
      legacyUploaded: legacyUploaded,
    );
  }

  /// 单条记录上行字段（形态 B / bulk 共用）
  Map<String, dynamic> _recordFields(SolveRecordEntity r) => {
        'local_id': r.id,
        'question_text': r.questionText,
        'answer': r.answer,
        'solution': r.solution,
        'knowledge_points': _decodeKp(r.knowledgePoints),
        // 原始解题时间（后端按时间衰减算薄弱点，不能用接收时间）
        'created_at': r.createdAt.toUtc().toIso8601String(),
        'ai_model': r.aiModel,
        'latency_ms': r.latencyMs,
        'tokens_used': r.tokensUsed,
        'matched': r.matched,
        'action_type': r.actionType,
        'user_feedback': r.userFeedback,
        'image_path': r.imagePath,
        'subject': r.subject,
      };

  /// 待删除队列（本地已删、后端待删的墓碑）重试：删除成功即移除。
  /// @return 成功删除的条数
  Future<int> flushPendingDeletes() async {
    var done = 0;
    try {
      final pending = await _db.pendingDeleteDao.getAll();
      for (final p in pending) {
        try {
          final ok = await _api.deleteSolveRecord(p.remoteId);
          if (ok) {
            await _db.pendingDeleteDao.remove(p.remoteId);
            done++;
          }
        } catch (_) {
          // 网络/后端失败：保留待下次重试
        }
      }
    } catch (_) {
      // 忽略
    }
    return done;
  }

  /// 旧版窗口下拉（同步 v2 接口不可用时的兜底）：
  /// 仅正确=近1个月 / 错误=近3个月。后端未适配或失败时静默。
  Future<int> pullSolveRecords() async {
    var applied = 0;
    try {
      // 本地"待删除"主键：下拉时一律跳过，真正实现删除
      final tombstone = await _db.pendingDeleteDao.getAllRemoteIds();
      final rows = await _api.fetchSolveRecords(
        correctDays: 30,
        wrongDays: 90,
      );
      for (final row in rows) {
        if (await _applyServerRow(row, tombstone)) applied++;
      }
    } catch (_) {
      // 后端未实现下拉接口或网络失败：静默，仅保留上行能力。
    }
    return applied;
  }

  /// 同步 v2 下行：首次全量、之后增量（分页 + 服务端删除列表）。
  Future<({int applied, int deleted})> pullIncremental() async {
    final last = await _api.getLastSyncAt();
    final tombstone = await _db.pendingDeleteDao.getAllRemoteIds();
    final firstSync = last == null || last.isEmpty;
    var applied = 0;
    var deleted = 0;
    String? cursor;
    String? serverTime;

    while (true) {
      SolveRecordPage? page;
      try {
        page = await _api.fetchSolveRecordPage(
          all: firstSync,
          updatedSince: firstSync ? null : last,
          limit: 200,
          cursor: cursor,
        );
      } catch (_) {
        page = null;
      }
      if (page == null) {
        // 旧后端：退回窗口拉取（保证仍能工作）
        applied += await pullSolveRecords();
        return (applied: applied, deleted: deleted);
      }

      serverTime = page.serverTime ?? serverTime;
      for (final row in page.items) {
        if (await _applyServerRow(row, tombstone)) applied++;
      }
      for (final id in page.deletedIds) {
        if (tombstone.contains(id)) continue;
        await _db.solveRecordDao.deleteByRemoteId(id);
        deleted++;
      }

      final next = page.nextCursor;
      if (next == null || next.isEmpty) break;
      cursor = next;
    }

    // 记录服务端时间，避免设备时钟偏差导致漏拉。
    // 若后端没返回 server_time（未实现 v2），**不要**写入本地 last_sync：
    // 否则下次会按增量拉取，可能永久漏掉更早的记录。
    final stamp = serverTime ?? last;
    if (stamp != null && stamp.isNotEmpty) {
      await _api.setLastSyncAt(stamp);
    }
    return (applied: applied, deleted: deleted);
  }

  /// 应用一条服务端记录：状态合并（不降级）+ 防重复 + upsert。
  ///
  /// 防重复：后端清库后本地旧 `remoteId` 全部失效，若该条在本地存在
  /// （题干 + 解题时间一致），先写回新 id 再更新，绝不重复插入。
  Future<bool> _applyServerRow(
    Map<String, dynamic> row,
    Set<int> tombstone,
  ) async {
    final remoteId = (row['id'] as num?)?.toInt();
    if (remoteId == null || remoteId <= 0) return false;
    if (tombstone.contains(remoteId)) return false; // 待删除：跳过回写

    final questionText = row['question_text']?.toString() ?? '';
    final createdAt = row['created_at'] is String
        ? DateTime.tryParse(row['created_at'] as String)
        : null;

    var local = await _db.solveRecordDao.getByRemoteId(remoteId);
    if (local == null && createdAt != null && questionText.isNotEmpty) {
      final byContent = await _db.solveRecordDao.findByQuestionAndTime(
        questionText,
        createdAt,
      );
      if (byContent != null) {
        await _db.solveRecordDao.setRemoteId(byContent.id, remoteId);
        local = byContent;
      }
    }

    // 四色状态（正确/错误/疑问/重答）：优先 action_type，其次 status。
    final rawAction =
        (row['action_type'] ?? row['status'])?.toString().trim() ?? '';
    final rawFeedback = row['user_feedback']?.toString().trim() ?? '';
    final isFeedback = rawAction == 'correct' ||
        rawAction == 'partial' ||
        rawAction == 'wrong' ||
        rawFeedback == 'correct' ||
        rawFeedback == 'partial' ||
        rawFeedback == 'wrong';

    // 后端未回传明确反馈（缺失/空串/none）时绝不覆盖本地已标记的状态。
    final localFeedback = local?.userFeedback ?? 'none';
    final localHasFeedback =
        const ['correct', 'partial', 'wrong'].contains(localFeedback);

    String actionType;
    String userFeedback;
    if (isFeedback && (local == null || local.synced)) {
      userFeedback = rawFeedback.isNotEmpty ? rawFeedback : rawAction;
      actionType = rawAction.isNotEmpty ? rawAction : userFeedback;
    } else if (localHasFeedback) {
      actionType = local!.actionType;
      userFeedback = localFeedback;
    } else {
      actionType =
          rawAction.isNotEmpty ? rawAction : (local?.actionType ?? 'solve');
      userFeedback = 'none';
    }

    await _db.solveRecordDao.upsertFromBackend(
      remoteId: remoteId,
      questionText: questionText,
      answer: row['answer']?.toString() ?? '',
      solution: row['solution']?.toString() ?? '',
      // 后端未回传反馈时不默认成 correct，避免把无反馈记录误标为"正确"
      userFeedback: userFeedback,
      actionType: actionType,
      knowledgePoints: row['knowledge_points'] is List
          ? jsonEncode(row['knowledge_points'])
          : '[]',
      aiModel: row['ai_model']?.toString() ?? '',
      latencyMs: (row['latency_ms'] as num?)?.toInt() ?? 0,
      tokensUsed: (row['tokens_used'] as num?)?.toInt() ?? 0,
      matched: row['matched'] == true,
      subject: row['subject']?.toString().trim().isNotEmpty == true
          ? row['subject'].toString().trim()
          : '未分类',
      createdAt: createdAt,
    );
    return true;
  }

  /// 解析本地 knowledge_points（drift 中存的是 JSON 数组字符串）
  List<String> _decodeKp(String raw) {
    try {
      final v = jsonDecode(raw);
      if (v is List) return v.map((e) => e.toString()).toList();
    } catch (_) {}
    return const [];
  }

  /// 手动同步入口（同步 v2）：
  /// 墓碑重试 → **全量上行** → 按 id 映射回写 → 增量/全量下行。
  ///
  /// 后端清库后依然会全量回传本地数据，不再出现"提示成功但 0 条"。
  Future<SyncResult> syncAll() async {
    // 1) 先重试"本地已删、后端待删"的墓碑，避免把已删记录又推回服务器
    await flushPendingDeletes();
    // 2) 全量上行（后端按 client_ref / content_key 去重落盘并回传真实 id）
    final push = await pushAllRecords();
    // 3) 下行：首次全量、之后增量，并处理服务端下发的删除列表
    final pull = await pullIncremental();
    return SyncResult(
      uploaded: push.uploaded,
      uploadFailed: push.failed,
      inserted: push.inserted,
      updated: push.updated,
      duplicated: push.duplicated,
      legacyUploaded: push.legacyUploaded,
      pulled: pull.applied,
      deleted: pull.deleted,
    );
  }
}
