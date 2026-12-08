import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/errors/api_error.dart';
import '../data/models/finance_models.dart';
import '../data/repositories/app_repository.dart';
import 'staff_queues_controller.dart' show QueueState;

/// Finance work: the refund queue and partner settlement batches. The server decides who may see each list and which
/// actions each row offers; this controller reports what it answers and reloads the list after every action.
class FinanceController extends ChangeNotifier {
  FinanceController(this._repo);

  static const int pageSize = 20;

  final AppRepository _repo;
  final refunds = QueueState<FinanceRefund>();
  final settlements = QueueState<FinanceSettlement>();

  /// The signed-in person's refund approval limit ("" = no upper limit, null = may not approve).
  String? approvalLimit;

  /// Id of the row an action is running on (its buttons are disabled meanwhile).
  String? busyId;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void reset() {
    if (!refunds.loaded && !settlements.loaded && !refunds.loading && !settlements.loading && busyId == null && approvalLimit == null) return;
    refunds.clear();
    settlements.clear();
    approvalLimit = null;
    busyId = null;
    scheduleMicrotask(_notify);
  }

  Future<void> loadRefunds({String? status, bool more = false}) async {
    final q = refunds;
    if (more && (q.loading || !q.hasMore)) return;
    q.status = status ?? q.status;
    final gen = more ? q.generation : ++q.generation;
    q.loading = true;
    if (!more) q.error = null;
    _notify();
    try {
      final page = await _repo.financeRefunds(status: q.status, offset: more ? q.items.length : 0, limit: pageSize);
      if (gen != q.generation) return;
      q.items = more ? [...q.items, ...page.items] : page.items;
      q.total = page.total;
      approvalLimit = page.approvalLimit;
    } catch (e) {
      if (gen != q.generation) return;
      if (!more) q.items = <FinanceRefund>[];
      q.error = describeApiErrorTh(e);
    }
    q.loading = false;
    q.loaded = true;
    _notify();
  }

  Future<void> loadSettlements({String? status, bool more = false}) async {
    final q = settlements;
    if (more && (q.loading || !q.hasMore)) return;
    q.status = status ?? q.status;
    final gen = more ? q.generation : ++q.generation;
    q.loading = true;
    if (!more) q.error = null;
    _notify();
    try {
      final page = await _repo.financeSettlements(status: q.status, offset: more ? q.items.length : 0, limit: pageSize);
      if (gen != q.generation) return;
      q.items = more ? [...q.items, ...page.items] : page.items;
      q.total = page.total;
    } catch (e) {
      if (gen != q.generation) return;
      if (!more) q.items = <FinanceSettlement>[];
      q.error = describeApiErrorTh(e);
    }
    q.loading = false;
    q.loaded = true;
    _notify();
  }

  /// approve / reject / execute (pay out again after a PSP failure). Returns the server's new status; throws ApiError.
  Future<String> refundAction(String id, String action, {String reason = ''}) => _busy(id, () async {
        final status = switch (action) {
          'approve' => await _repo.decideRefund(id: id, approve: true, reason: reason),
          'reject' => await _repo.decideRefund(id: id, approve: false, reason: reason),
          'execute' => await _repo.retryRefund(id),
          _ => throw const ApiError(code: 'VALIDATION_ERROR', message: 'unknown refund action'),
        };
        unawaited(loadRefunds());
        return status;
      });

  /// review / approve / payout of a settlement batch; throws ApiError.
  Future<void> settlementAction(String id, String action) => _busy(id, () async {
        await _repo.settlementAction(id: id, action: action);
        unawaited(loadSettlements());
      });

  Future<T> _busy<T>(String id, Future<T> Function() run) async {
    busyId = id;
    _notify();
    try {
      return await run();
    } finally {
      busyId = null;
      _notify();
    }
  }

  // Legal entities (design 0006): the form keeps its own state; these only pass the calls through.
  Future<LegalEntity?> legalEntity({String? partnerId}) => _repo.legalEntity(partnerId: partnerId);
  Future<LegalEntity> saveLegalEntity(LegalEntityInput input, {String? partnerId}) => _repo.saveLegalEntity(input, partnerId: partnerId);
  Future<LegalEntity> verifyLegalEntity(String id) => _repo.verifyLegalEntity(id);
  Future<Uri> taxDocumentPrintLink(String documentId) => _repo.taxDocumentPrintLink(documentId);
}
