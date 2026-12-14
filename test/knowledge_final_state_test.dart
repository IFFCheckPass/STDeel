/// 知识点「最终状态」口径回归测试 - 思谛 STDeel
///
/// 验证用户确认的口径：**知识点统计只反映每道题的最终反馈状态，不做历史累计**。
/// 覆盖四个必须成立的行为：
///   1. 重答/疑问（置 none）必须回退知识点计数；
///   2. 同状态重复打点不重复计数（幂等）；
///   3. 错误→正确 不得出现"既对又错"；
///   4. 计数下限为 0，撤销不会变负。
library;

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stdeel/data/daos/knowledge_dao.dart';
import 'package:stdeel/data/database.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  /// 插入一条解题记录，返回本地主键。
  Future<int> seedRecord({
    String kps = '["三角函数"]',
    String subject = '数学',
  }) async {
    return db.solveRecordDao.insert(
      SolveRecordsCompanion.insert(
        questionText: '已知 sinA=1/2，求 A',
        answer: const Value('30°'),
        solution: const Value('略'),
        knowledgePoints: Value(kps),
        subject: Value(subject),
        userFeedback: const Value('none'),
        actionType: const Value('solve'),
      ),
    );
  }

  Future<KnowledgeMasteryEntity?> kp(String name) async {
    final all = await db.knowledgeDao.getAll();
    return all.where((e) => e.knowledgePoint == name).firstOrNull;
  }

  group('反馈状态 → 知识点增量（唯一口径）', () {
    test('deltaFor 映射正确', () {
      expect(KnowledgeDao.deltaFor('correct'), (1, 0));
      expect(KnowledgeDao.deltaFor('wrong'), (0, 1));
      expect(KnowledgeDao.deltaFor('partial'), (1, 1));
      expect(KnowledgeDao.deltaFor('none'), (0, 0));
      expect(KnowledgeDao.deltaFor('未知状态'), (0, 0));
    });
  });

  group('知识点反映最终状态', () {
    test('标错误 → 重答置 none：wrongCount 必须回退', () async {
      final id = await seedRecord();
      final kps = ['三角函数'];

      // 标错误
      final old1 = await db.solveRecordDao.updateFeedback(id, 'wrong');
      expect(old1, 'none');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old1!,
        newFeedback: 'wrong',
        oldKnowledgePoints: kps,
        newKnowledgePoints: kps,
        subject: '数学',
      );
      expect((await kp('三角函数'))!.wrongCount, 1);

      // 重答：overwriteAnswer 置 none，并返回原状态供回退
      final before = await db.solveRecordDao.overwriteAnswer(
        id: id,
        answer: '新答案',
        solution: '新解答',
        aiModel: 'm',
        latencyMs: 1,
        tokensUsed: 1,
        knowledgePoints: '["三角函数"]',
        actionType: 'retry',
      );
      expect(before, isNotNull);
      expect(before!.feedback, 'wrong');

      // 关键：回退后 wrongCount 归零，题目也已退出错题本
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: before.feedback,
        newFeedback: 'none',
        oldKnowledgePoints: before.knowledgePoints,
        newKnowledgePoints: const [],
        subject: '数学',
      );
      expect((await kp('三角函数'))!.wrongCount, 0);
      expect((await kp('三角函数'))!.correctCount, 0);

      final wrongList = await db.solveRecordDao.getByFeedbackAny(['wrong', 'partial']);
      expect(wrongList, isEmpty, reason: '重答后题目必须退出错题本');
    });

    test('同状态重复打点：幂等，不重复计数', () async {
      final id = await seedRecord();
      final kps = ['三角函数'];

      for (var i = 0; i < 3; i++) {
        final old = await db.solveRecordDao.updateFeedback(id, 'wrong');
        await db.knowledgeDao.applyFeedbackTransition(
          oldFeedback: old!,
          newFeedback: 'wrong',
          oldKnowledgePoints: kps,
          newKnowledgePoints: kps,
          subject: '数学',
        );
      }
      // 点 3 次错误，最终只反映 1 次
      expect((await kp('三角函数'))!.wrongCount, 1);
    });

    test('错误 → 正确：不得既对又错', () async {
      final id = await seedRecord();
      final kps = ['三角函数'];

      final old1 = await db.solveRecordDao.updateFeedback(id, 'wrong');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old1!,
        newFeedback: 'wrong',
        oldKnowledgePoints: kps,
        newKnowledgePoints: kps,
        subject: '数学',
      );

      final old2 = await db.solveRecordDao.updateFeedback(id, 'correct');
      expect(old2, 'wrong');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old2!,
        newFeedback: 'correct',
        oldKnowledgePoints: kps,
        newKnowledgePoints: kps,
        subject: '数学',
      );

      final k = (await kp('三角函数'))!;
      expect(k.wrongCount, 0, reason: '转为正确后错误计数必须撤销');
      expect(k.correctCount, 1);
    });

    test('部分错误 → 正确：半掌握被完整撤销', () async {
      final id = await seedRecord();
      final kps = ['三角函数'];

      final old1 = await db.solveRecordDao.updateFeedback(id, 'partial');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old1!,
        newFeedback: 'partial',
        oldKnowledgePoints: kps,
        newKnowledgePoints: kps,
        subject: '数学',
      );
      var k = (await kp('三角函数'))!;
      expect(k.correctCount, 1);
      expect(k.wrongCount, 1);

      final old2 = await db.solveRecordDao.updateFeedback(id, 'correct');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old2!,
        newFeedback: 'correct',
        oldKnowledgePoints: kps,
        newKnowledgePoints: kps,
        subject: '数学',
      );
      k = (await kp('三角函数'))!;
      expect(k.wrongCount, 0);
      expect(k.correctCount, 1, reason: 'partial 的 correct 已撤销，再加 correct 的 1');
    });

    test('撤销不存在的知识点：不创建负数记录', () async {
      // 题目从未标过反馈，直接从 wrong 撤销
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: 'wrong',
        newFeedback: 'none',
        oldKnowledgePoints: const ['从未出现过的知识点'],
        newKnowledgePoints: const [],
        subject: '数学',
      );
      expect(await kp('从未出现过的知识点'), isNull);
    });

    test('计数下限为 0：多次撤销不会变负', () async {
      final id = await seedRecord();
      final kps = ['三角函数'];

      final old1 = await db.solveRecordDao.updateFeedback(id, 'wrong');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old1!,
        newFeedback: 'wrong',
        oldKnowledgePoints: kps,
        newKnowledgePoints: kps,
        subject: '数学',
      );
      expect((await kp('三角函数'))!.wrongCount, 1);

      // 连续撤销两次（模拟异常重复回退），不得出现负数
      for (var i = 0; i < 2; i++) {
        await db.knowledgeDao.applyFeedbackTransition(
          oldFeedback: 'wrong',
          newFeedback: 'none',
          oldKnowledgePoints: kps,
          newKnowledgePoints: const [],
          subject: '数学',
        );
      }
      expect((await kp('三角函数'))!.wrongCount, 0);
    });

    test('重答改写知识点：撤销用旧知识点，不误扣新知识点', () async {
      // 原题知识点 A，标错误后重答，AI 返回知识点 B
      final id = await seedRecord(kps: '["知识点A"]');
      final old1 = await db.solveRecordDao.updateFeedback(id, 'wrong');
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: old1!,
        newFeedback: 'wrong',
        oldKnowledgePoints: const ['知识点A'],
        newKnowledgePoints: const ['知识点A'],
        subject: '数学',
      );

      final before = await db.solveRecordDao.overwriteAnswer(
        id: id,
        answer: '新答案',
        solution: '新解答',
        aiModel: 'm',
        latencyMs: 1,
        tokensUsed: 1,
        knowledgePoints: '["知识点B"]',
        actionType: 'retry',
      );
      await db.knowledgeDao.applyFeedbackTransition(
        oldFeedback: before!.feedback,
        newFeedback: 'none',
        oldKnowledgePoints: before.knowledgePoints,
        newKnowledgePoints: const [],
        subject: '数学',
      );

      expect((await kp('知识点A'))!.wrongCount, 0, reason: '旧知识点必须被撤销');
      expect(await kp('知识点B'), isNull, reason: '新知识点未被扣减，不应凭空出现');
    });
  });

  group('数据兼容性', () {
    test('老数据：无反馈记录不产生任何知识点计数', () async {
      await seedRecord();
      expect(await db.knowledgeDao.getAll(), isEmpty);
    });

    test('updateFeedback 返回变更前状态（供迁移使用）', () async {
      final id = await seedRecord();
      expect(await db.solveRecordDao.updateFeedback(id, 'wrong'), 'none');
      expect(await db.solveRecordDao.updateFeedback(id, 'correct'), 'wrong');
      expect(await db.solveRecordDao.updateFeedback(id, 'correct'), 'correct');
      // 不存在的记录返回 null，不抛异常
      expect(await db.solveRecordDao.updateFeedback(99999, 'wrong'), isNull);
    });
  });
}
