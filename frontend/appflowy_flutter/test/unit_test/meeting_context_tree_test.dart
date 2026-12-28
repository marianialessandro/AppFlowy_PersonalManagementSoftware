import 'package:appflowy/plugins/workspace_meetings/meetings_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Context paths and filters support more than one thousand levels', () {
    const depth = 1200;
    final chain = [
      for (var level = 1; level <= depth; level++)
        MeetingContext(id: level, parentId: level == 1 ? null : level - 1, name: 'Level $level'),
    ];
    final tree = MeetingContextTree([
      ...chain,
      const MeetingContext(id: depth + 1, parentId: null, name: 'Other root'),
    ]);

    expect(tree.path(depth), chain.map((node) => node.name).join(' › '));
    expect(tree.subtree(1), chain.map((node) => node.id).toSet());
    expect(tree.subtree(depth), {depth});
  });

  test('Saved rules preserve nested logic, relative dates and sort priority', () {
    final today = DateTime(2026, 12, 20);
    final filters = MeetingFilters(
      quick: const [MeetingFilterRule(field: MeetingFilterField.date, operation: MeetingFilterOperation.relative)],
      advanced: const MeetingFilterGroup(rules: [
        MeetingFilterGroup(matchAny: true, rules: [
          MeetingFilterRule(field: MeetingFilterField.status, operation: MeetingFilterOperation.isValue, values: ['Held']),
          MeetingFilterRule(field: MeetingFilterField.area, operation: MeetingFilterOperation.contains, values: ['IT']),
        ],),
        MeetingFilterRule(field: MeetingFilterField.project, operation: MeetingFilterOperation.startsWith, query: 'Plat'),
      ],),
    );
    const orders = [(field: MeetingSortField.area, descending: false), (field: MeetingSortField.date, descending: true)];
    final view = MeetingView(id: 1, name: 'Overview', filters: filters, orders: orders);
    final saved = MeetingView.fromJson(view.toJson());
    final matches = saved.filters.predicate(MeetingContextTree([]), today)!;
    Meeting meeting(int day, {String status = 'Held', String area = '', String project = 'Platform'}) => Meeting(contextId: 1, date: DateTime.utc(2026, 12, day), title: 'Meeting', status: status, area: area, project: project);

    expect(saved.orders, orders);
    expect(saved.filters.advanced?.conditionCount, 3);
    expect(matches(meeting(14)), isTrue);
    expect(matches(meeting(20, status: 'Scheduled', area: 'IT, HR')), isTrue);
    expect(matches(meeting(13)), isFalse);
    expect(matches(meeting(20, status: 'Scheduled', area: 'HR')), isFalse);
    expect(matches(meeting(20, project: 'Design')), isFalse);
  });

  test('Existing MySQL records still match their original field values', () {
    final view = MeetingView.fromJson({
      'id': 1,
      'name': 'Overview',
      'context_id': 3,
      'project': 'Platform',
      'status': 'Held',
      'sort_field': 'date',
      'sort_descending': 1,
    });
    final tree = MeetingContextTree(const [MeetingContext(id: 3, parentId: null, name: 'Platform'), MeetingContext(id: 4, parentId: 3, name: 'Release')]);
    final today = DateTime(2026, 12, 20);
    final matches = view.filters.predicate(tree, today)!;
    expect(matches(Meeting(contextId: 4, date: today, title: 'Release', project: 'Platform', status: 'Held')), isTrue);
    expect(matches(Meeting(contextId: 4, date: today, title: 'Release', project: 'platform', status: 'Held')), isFalse);
    expect(view.toJson()['context_id'], 3);
    expect(view.toJson()['status'], 'Held');
    expect(view.orders.single, MeetingView.defaultOrder);
  });
}
