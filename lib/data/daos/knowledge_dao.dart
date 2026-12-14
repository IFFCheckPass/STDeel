/// 知识点 DAO - 思谛 STDeel
library;

import 'package:drift/drift.dart';

import '../database.dart';
import '../tables.dart';

part 'knowledge_dao.g.dart';

@DriftAccessor(tables: [KnowledgeMastery])
class KnowledgeDao extends DatabaseAccessor<AppDatabase>
    with _$KnowledgeDaoMixin {
  KnowledgeDao(super.db);

  /// upsert：知识点已存在则累加，否则插入。
  ///
  /// 归并时以知识点名称为键；[subject] 仅在建新知识点时生效，
  /// 已有知识点忽略传入的 subject（学科归属由用户在知识点管理页维护）。
  Future<void> upsert({
    required String knowledgePoint,
    String subject = '未分类',
    int deltaCorrect = 0,
    int deltaWrong = 0,
  }) async {
    final existing = await (select(knowledgeMastery)
          ..where((t) => t.knowledgePoint.equals(knowledgePoint))
          ..limit(1))
        .getSingleOrNull();

    if (existing == null) {
      await into(knowledgeMastery).insert(KnowledgeMasteryCompanion.insert(
        knowledgePoint: knowledgePoint,
        subject: Value(subject),
        correctCount: Value(deltaCorrect),
        wrongCount: Value(deltaWrong),
      ));
    } else {
      await (update(knowledgeMastery)
            ..where((t) => t.id.equals(existing.id)))
          .write(KnowledgeMasteryCompanion(
        correctCount: Value(existing.correctCount + deltaCorrect),
        wrongCount: Value(existing.wrongCount + deltaWrong),
        updatedAt: Value(DateTime.now()),
      ));
    }
  }

  /// 给指定知识点重设学科归属（知识点管理分学科）
  Future<void> setSubject(String knowledgePoint, String subject) async {
    final existing = await (select(knowledgeMastery)
          ..where((t) => t.knowledgePoint.equals(knowledgePoint))
          ..limit(1))
        .getSingleOrNull();
    if (existing == null) return;
    await (update(knowledgeMastery)
          ..where((t) => t.id.equals(existing.id)))
        .write(KnowledgeMasteryCompanion(
      subject: Value(subject.trim().isEmpty ? '未分类' : subject.trim()),
      updatedAt: Value(DateTime.now()),
    ));
  }

  /// 某个学科下的知识点列表
  Future<List<KnowledgeMasteryEntity>> getBySubject(String subject) =>
      (select(knowledgeMastery)
            ..where((t) => t.subject.equals(subject))
            ..orderBy([(t) => OrderingTerm.desc(t.correctCount)]))
          .get();

  /// 所有学科集合（用于顶部分学科筛选）
  Future<List<String>> getAllSubjects() async {
    final rows = await select(knowledgeMastery).get();
    final subjects = rows
        .map((r) => r.subject)
        .where((s) => s.trim().isNotEmpty)
        .toSet();
    return subjects.toList();
  }

  Future<List<KnowledgeMasteryEntity>> getAll() =>
      select(knowledgeMastery).get();

  /// 反馈状态 → 知识点增量（**唯一口径**，勿在别处重复实现）。
  ///
  /// - `correct`：正确 +1
  /// - `wrong`：错误 +1
  /// - `partial`：半掌握，正确 +1、错误 +1
  /// - `none` / 其它：无增量
  static (int correct, int wrong) deltaFor(String feedback) =>
      switch (feedback) {
        'correct' => (1, 0),
        'wrong' => (0, 1),
        'partial' => (1, 1),
        _ => (0, 0),
      };

  /// 按「原状态 → 新状态」迁移知识点计数（幂等，反映**最终状态**）。
  ///
  /// 口径（用户确认）：知识点统计只反映每道题的**最终**反馈状态，
  /// 不做历史累计。因此任何状态变更都必须"先撤销旧值、再累加新值"：
  ///   - 同状态重复打点（correct→correct）：净增 0，不会重复计数；
  ///   - 错误→重答（wrong→none）：撤销 wrong-1，题目退出错题本且知识点同步回退；
  ///   - 错误→正确（wrong→correct）：wrong-1、correct+1，同一题不再既对又错。
  ///
  /// [oldKnowledgePoints] 用于撤销旧值，[newKnowledgePoints] 用于累加新值——
  /// 重答会改写题目的知识点，两者可能不同，必须分别传入，否则撤销会扣错对象。
  /// 计数下限为 0，不会因撤销而变负。
  Future<void> applyFeedbackTransition({
    required String oldFeedback,
    required String newFeedback,
    List<String> oldKnowledgePoints = const [],
    List<String> newKnowledgePoints = const [],
    String subject = '未分类',
  }) async {
    if (oldFeedback == newFeedback) return; // 幂等：状态未变不计数
    final oldDelta = deltaFor(oldFeedback);
    final newDelta = deltaFor(newFeedback);

    // 撤销旧状态（用旧知识点）
    for (final kp in oldKnowledgePoints) {
      if (oldDelta.$1 != 0 || oldDelta.$2 != 0) {
        await _adjust(
          knowledgePoint: kp,
          subject: subject,
          deltaCorrect: -oldDelta.$1,
          deltaWrong: -oldDelta.$2,
        );
      }
    }
    // 累加新状态（用新知识点）
    for (final kp in newKnowledgePoints) {
      if (newDelta.$1 != 0 || newDelta.$2 != 0) {
        await _adjust(
          knowledgePoint: kp,
          subject: subject,
          deltaCorrect: newDelta.$1,
          deltaWrong: newDelta.$2,
        );
      }
    }
  }

  /// 内部：按增量调整计数（下限 0，避免撤销导致负数）。
  /// 知识点不存在时仅在增量为正时创建；撤销不存在的知识点直接跳过。
  Future<void> _adjust({
    required String knowledgePoint,
    required String subject,
    required int deltaCorrect,
    required int deltaWrong,
  }) async {
    if (deltaCorrect == 0 && deltaWrong == 0) return;
    final existing = await (select(knowledgeMastery)
          ..where((t) => t.knowledgePoint.equals(knowledgePoint))
          ..limit(1))
        .getSingleOrNull();

    if (existing == null) {
      // 仅正增量才新建；负增量（撤销）说明本就没有累计，直接跳过。
      if (deltaCorrect <= 0 && deltaWrong <= 0) return;
      await into(knowledgeMastery).insert(KnowledgeMasteryCompanion.insert(
        knowledgePoint: knowledgePoint,
        subject: Value(subject),
        correctCount: Value(deltaCorrect > 0 ? deltaCorrect : 0),
        wrongCount: Value(deltaWrong > 0 ? deltaWrong : 0),
      ));
      return;
    }
    await (update(knowledgeMastery)..where((t) => t.id.equals(existing.id)))
        .write(KnowledgeMasteryCompanion(
      correctCount: Value(
        (existing.correctCount + deltaCorrect).clamp(0, 1 << 30),
      ),
      wrongCount: Value(
        (existing.wrongCount + deltaWrong).clamp(0, 1 << 30),
      ),
      updatedAt: Value(DateTime.now()),
    ));
  }

  /// 错误率 > 50% 视为薄弱
  Future<List<KnowledgeMasteryEntity>> getWeakPoints() {
    final query = select(knowledgeMastery);
    query.where((t) =>
        t.wrongCount.isBiggerThanValue(0) &
        // wrongCount / (correct+wrong) > 0.5  ⟺  wrongCount > correctCount
        t.wrongCount.isBiggerThan(t.correctCount));
    query.orderBy([(t) => OrderingTerm.desc(t.wrongCount)]);
    return query.get().then((rows) => rows.where((r) {
      final total = r.correctCount + r.wrongCount;
      if (total == 0) return false;
      return (r.wrongCount / total) > 0.5;
    }).toList());
  }

  /// 备份导入：以绝对计数写入（无则新建，有则覆盖正确/错误计数并更新学科归属）。
  Future<void> importAbsolute({
    required String knowledgePoint,
    required String subject,
    required int correctCount,
    required int wrongCount,
  }) async {
    final existing = await (select(knowledgeMastery)
          ..where((t) => t.knowledgePoint.equals(knowledgePoint))
          ..limit(1))
        .getSingleOrNull();
    if (existing == null) {
      await into(knowledgeMastery).insert(KnowledgeMasteryCompanion.insert(
        knowledgePoint: knowledgePoint,
        subject: Value(subject),
        correctCount: Value(correctCount),
        wrongCount: Value(wrongCount),
      ));
    } else {
      await (update(knowledgeMastery)
            ..where((t) => t.id.equals(existing.id)))
          .write(KnowledgeMasteryCompanion(
        subject: Value(subject),
        correctCount: Value(correctCount),
        wrongCount: Value(wrongCount),
        updatedAt: Value(DateTime.now()),
      ));
    }
  }
}
