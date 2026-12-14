/// 解题记录 DAO - 思谛 STDeel
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'solve_record_dao.g.dart';

@DriftAccessor(tables: [SolveRecords])
class SolveRecordDao extends DatabaseAccessor<AppDatabase>
    with _$SolveRecordDaoMixin {
  SolveRecordDao(super.db);

  Future<int> insert(SolveRecordsCompanion entry) =>
      into(solveRecords).insert(entry);

  /// 删除单条记录（本地删除；删除前的 remoteId 由调用方读取用于同步后端）
  Future<int> deleteById(int id) =>
      (delete(solveRecords)..where((t) => t.id.equals(id))).go();

  Future<List<SolveRecordEntity>> getAll() =>
      (select(solveRecords)
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  /// 按本地主键取单条记录（重答/疑问取原图用）
  Future<SolveRecordEntity?> getById(int id) =>
      (select(solveRecords)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// 按后端主键取单条记录（下拉同步比对状态用，避免用旧数据覆盖本地反馈）
  Future<SolveRecordEntity?> getByRemoteId(int remoteId) =>
      (select(solveRecords)..where((t) => t.remoteId.equals(remoteId)))
          .getSingleOrNull();

  /// 获取所有标记为某反馈（correct / partial / wrong）的记录
  Future<List<SolveRecordEntity>> getByFeedback(String feedback) =>
      (select(solveRecords)
            ..where((t) => t.userFeedback.equals(feedback))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  /// 获取标记为任一反馈的记录（错题复习：wrong + partial）
  Future<List<SolveRecordEntity>> getByFeedbackAny(List<String> feedbacks) =>
      (select(solveRecords)
            ..where((t) => t.userFeedback.isIn(feedbacks))
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  /// 更新单条记录的反馈（同时标记为未同步，并记录最近动作类型用于四色标记）。
  ///
  /// 返回**变更前**的 `userFeedback`（记录不存在时返回 null），供调用方
  /// 按「原状态 → 新状态」迁移知识点计数（知识点反映最终状态，见
  /// [KnowledgeDao.applyFeedbackTransition]）。旧实现只返回影响行数，
  /// 调用方无法得知原状态，导致重复打点会重复累加知识点。
  Future<String?> updateFeedback(int id, String feedback) async {
    final before = await getById(id);
    if (before == null) return null;
    await (update(solveRecords)..where((t) => t.id.equals(id)))
        .write(SolveRecordsCompanion(
      userFeedback: Value(feedback),
      actionType: Value(feedback),
      synced: const Value(false),
    ));
    return before.userFeedback;
  }

  /// 取记录的知识点（JSON 数组字符串 → 列表），用于知识点统计迁移。
  static List<String> decodeKnowledgePoints(String raw) {
    try {
      final v = jsonDecode(raw);
      if (v is List) return v.map((e) => e.toString()).toList();
    } catch (_) {}
    return const [];
  }

  /// 按 id 覆盖答案/解答/模型等字段（重答/疑问场景），同时标记为未同步。
  ///
  /// 状态口径（用户确认）：重答/疑问意味着"AI 答的有问题、需要复核"，
  /// 因此把 `userFeedback` 置为 `none`（题目退出错题本），`actionType` 记为
  /// `retry`/`detail` 用于四色标记。
  ///
  /// 返回变更前的 `(userFeedback, knowledgePoints)`，供调用方**回退知识点统计**
  /// ——旧实现只覆盖题目状态而不回退知识点，会造成"题目已不是错题，
  /// 但知识点仍记着错 1 次"的口径不一致。
  Future<({String feedback, List<String> knowledgePoints})?> overwriteAnswer({
    required int id,
    required String answer,
    required String solution,
    required String aiModel,
    required int latencyMs,
    required int tokensUsed,
    String? knowledgePoints,
    String actionType = 'retry',
    String? subject,
  }) async {
    final before = await getById(id);
    await (update(solveRecords)..where((t) => t.id.equals(id))).write(
      SolveRecordsCompanion(
        answer: Value(answer),
        solution: Value(solution),
        aiModel: Value(aiModel),
        latencyMs: Value(latencyMs),
        tokensUsed: Value(tokensUsed),
        knowledgePoints:
            knowledgePoints == null ? const Value.absent() : Value(knowledgePoints),
        subject: subject == null ? const Value.absent() : Value(subject),
        matched: const Value(false),
        userFeedback: const Value('none'),
        actionType: Value(actionType),
        synced: const Value(false),
      ),
    );
    if (before == null) return null;
    return (
      feedback: before.userFeedback,
      knowledgePoints: decodeKnowledgePoints(before.knowledgePoints),
    );
  }

  /// 取尚未同步至后端的记录
  Future<List<SolveRecordEntity>> getUnsynced() =>
      (select(solveRecords)..where((t) => t.synced.equals(false))).get();

  /// 标记单条记录为已同步
  Future<int> markSynced(int id) =>
      (update(solveRecords)..where((t) => t.id.equals(id)))
          .write(const SolveRecordsCompanion(synced: Value(true)));

  /// 标记单条记录为未同步（上传失败时保留重试可能）
  Future<int> markUnsynced(int id) =>
      (update(solveRecords)..where((t) => t.id.equals(id)))
          .write(const SolveRecordsCompanion(synced: Value(false)));

  /// 按后端主键删除本地记录（服务端下发 deleted 列表时使用）
  Future<int> deleteByRemoteId(int remoteId) =>
      (delete(solveRecords)..where((t) => t.remoteId.equals(remoteId))).go();

  /// 按「题干 + 解题时间」查找（同步 v2 防重复：后端清库后旧 remoteId 失效时，
  /// 用内容键兜底命中同一条本地记录，避免重复插入）
  ///
  /// 时间匹配必须带容差：后端 `created_at` 以 ISO8601 字符串往返，微秒精度会丢失，
  /// 严格 `equals` 会导致防重失效 → 下行时重复插入同一题。
  /// 容差取 ±2 秒（覆盖 ISO8601 往返的精度损失与秒级截断），**不改变**
  /// `content_key` 的计算口径（后端契约不变）。
  Future<SolveRecordEntity?> findByQuestionAndTime(
    String questionText,
    DateTime createdAt, {
    Duration tolerance = const Duration(seconds: 2),
  }) =>
      (select(solveRecords)
            ..where((t) =>
                t.questionText.equals(questionText) &
                t.createdAt.isBetweenValues(
                  createdAt.subtract(tolerance),
                  createdAt.add(tolerance),
                ))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
            ..limit(1))
          .getSingleOrNull();

  /// 写回后端主键 remoteId（上传成功后由同步服务调用），
  /// 使删除 / 反馈等后续操作能命中正确的服务器记录。
  Future<int> setRemoteId(int id, int remoteId) =>
      (update(solveRecords)..where((t) => t.id.equals(id)))
          .write(SolveRecordsCompanion(remoteId: Value(remoteId)));

  /// 按后端 remoteId 幂等写回（下拉同步用）。
  ///
  /// 该 remoteId 已存在则更新字段；不存在则插入一条新记录。
  /// @return 写入的本地自增 id
  Future<int> upsertFromBackend({
    required int remoteId,
    required String questionText,
    required String answer,
    required String solution,
    required String userFeedback,
    String actionType = 'solve',
    String knowledgePoints = '[]',
    String aiModel = '',
    int latencyMs = 0,
    int tokensUsed = 0,
    bool matched = false,
    String subject = '未分类',
    DateTime? createdAt,
  }) async {
    final rec = await (select(solveRecords)
          ..where((t) => t.remoteId.equals(remoteId)))
        .getSingleOrNull();
    final baseFields = SolveRecordsCompanion(
      questionText: Value(questionText),
      answer: Value(answer),
      solution: Value(solution),
      knowledgePoints: Value(knowledgePoints),
      subject: Value(subject),
      aiModel: Value(aiModel),
      latencyMs: Value(latencyMs),
      tokensUsed: Value(tokensUsed),
      matched: Value(matched),
      userFeedback: Value(userFeedback),
      actionType: Value(actionType),
      synced: const Value(true),
      remoteId: Value(remoteId),
      createdAt: Value(createdAt ?? DateTime.now()),
    );
    if (rec != null) {
      await (update(solveRecords)..where((t) => t.remoteId.equals(remoteId)))
          .write(baseFields);
      return rec.id;
    }
    return into(solveRecords).insert(
      SolveRecordsCompanion.insert(
        questionText: questionText,
        answer: Value(answer),
        solution: Value(solution),
        knowledgePoints: Value(knowledgePoints),
        subject: Value(subject),
        aiModel: Value(aiModel),
        latencyMs: Value(latencyMs),
        tokensUsed: Value(tokensUsed),
        matched: Value(matched),
        userFeedback: Value(userFeedback),
        actionType: Value(actionType),
        synced: const Value(true),
        remoteId: Value(remoteId),
        createdAt: Value(createdAt ?? DateTime.now()),
      ),
    );
  }

  /// 取所有已同步（存在后端 id）的记录
  Future<List<SolveRecordEntity>> getAllSynced() =>
      (select(solveRecords)
            ..where((t) => t.remoteId.isNotNull())
            ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
          .get();

  /// 备份导入的去重：同一题干 + 同一创建时间（±1 秒内）视为已存在，避免重复导入。
  ///
  /// 注意：必须在 SQL 层按时间窗口过滤后再判断，不能先 `limit(N)` 再内存比较——
  /// 旧实现 `limit(50)` 在同题干超过 50 条时会漏判，导致重复导入产生重复记录。
  Future<bool> existsBySourceKey(String questionText, int createdAtEpochMs) async {
    if (createdAtEpochMs <= 0) return false; // 无有效时间戳：不做去重判定
    final target = DateTime.fromMillisecondsSinceEpoch(createdAtEpochMs);
    final recs = await (select(solveRecords)
          ..where((t) =>
              t.questionText.equals(questionText) &
              t.createdAt.isBetweenValues(
                target.subtract(const Duration(seconds: 1)),
                target.add(const Duration(seconds: 1)),
              ))
          ..limit(1))
        .get();
    return recs.isNotEmpty;
  }

  /// 从备份还原一条解题记录（保留全部字段；synced 按备份原值）。
  Future<int> insertFromBackup(SolveRecordEntity e) =>
      into(solveRecords).insert(
        SolveRecordsCompanion.insert(
          questionText: e.questionText,
          answer: Value(e.answer),
          solution: Value(e.solution),
          knowledgePoints: Value(e.knowledgePoints),
          subject: Value(e.subject),
          aiModel: Value(e.aiModel),
          latencyMs: Value(e.latencyMs),
          tokensUsed: Value(e.tokensUsed),
          matched: Value(e.matched),
          userFeedback: Value(e.userFeedback),
          actionType: Value(e.actionType),
          synced: Value(e.synced),
          remoteId: Value(e.remoteId),
          imagePath: Value(e.imagePath),
          createdAt: Value(e.createdAt),
        ),
      );
}
