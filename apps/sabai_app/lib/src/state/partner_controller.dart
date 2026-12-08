import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/errors/api_error.dart';
import '../data/models/partner_models.dart';
import '../data/models/staff_models.dart';
import '../data/repositories/app_repository.dart';
import 'staff_queues_controller.dart' show QueueState;

/// The partner portal: which partners this person works for (GET /partner/me), the selected one, and its products,
/// bookings and settlements. What each person may see is decided by the server (can_manage / can_finance).
class PartnerController extends ChangeNotifier {
  PartnerController(this._repo);

  static const int pageSize = 20;

  final AppRepository _repo;
  List<PartnerMembership> memberships = const [];
  bool loadingMemberships = false;
  bool membershipsLoaded = false;
  String? membershipsError;
  String? selectedId;

  final products = QueueState<PartnerProduct>();
  final bookings = QueueState<PartnerBooking>();
  final settlements = QueueState<PartnerSettlement>();

  /// Capacity and price per day of one product (owner, partner admin).
  String? availabilityProductId;
  List<PartnerAvailabilityDay> availability = const [];
  List<PartnerInventoryItem> availabilityItems = const [];
  bool availabilityLoading = false;
  String? availabilityError;
  int _availabilityGen = 0;
  bool _disposed = false;

  PartnerMembership? get selected => memberships.where((m) => m.partnerId == selectedId).firstOrNull;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Another person may sign in on this device next: forget everything about the previous one.
  void reset() {
    if (!membershipsLoaded && !loadingMemberships && selectedId == null) return;
    memberships = const [];
    membershipsLoaded = false;
    membershipsError = null;
    selectedId = null;
    for (final q in [products, bookings, settlements]) {
      q.clear();
    }
    _clearAvailability();
    scheduleMicrotask(_notify);
  }

  Future<void> loadMemberships() async {
    loadingMemberships = true;
    membershipsError = null;
    _notify();
    try {
      memberships = await _repo.partnerMemberships();
      if (selected == null) selectedId = memberships.isEmpty ? null : memberships.first.partnerId;
    } catch (e) {
      memberships = const [];
      membershipsError = describeApiErrorTh(e);
    }
    loadingMemberships = false;
    membershipsLoaded = true;
    _notify();
  }

  void select(String partnerId) {
    if (partnerId == selectedId) return;
    selectedId = partnerId;
    for (final q in [products, bookings, settlements]) {
      q.clear();
    }
    _clearAvailability();
    _notify();
  }

  Future<void> _load<T>(QueueState<T> q, Future<StaffPage<T>> Function(String pid, int offset) fetch, {String? status, bool more = false}) async {
    final pid = selectedId;
    if (pid == null) return;
    if (more && (q.loading || !q.hasMore)) return;
    q.status = status ?? q.status;
    final gen = more ? q.generation : ++q.generation;
    q.loading = true;
    if (!more) q.error = null;
    _notify();
    try {
      final page = await fetch(pid, more ? q.items.length : 0);
      if (gen != q.generation || pid != selectedId) return;
      q.items = more ? [...q.items, ...page.items] : page.items;
      q.total = page.total;
    } catch (e) {
      if (gen != q.generation) return;
      if (!more) q.items = <T>[];
      q.error = describeApiErrorTh(e);
    }
    q.loading = false;
    q.loaded = true;
    _notify();
  }

  Future<void> loadProducts({bool more = false}) =>
      _load(products, (pid, offset) => _repo.partnerProducts(pid, offset: offset, limit: pageSize), more: more);

  /// Filter value for "waiting for us": paid and not yet confirmed or declined (server: ?to_confirm=true).
  static const toConfirmFilter = 'TO_CONFIRM';

  Future<void> loadBookings({String? status, bool more = false}) => _load(
      bookings,
      (pid, offset) => bookings.status == toConfirmFilter
          ? _repo.partnerBookings(pid, toConfirm: true, offset: offset, limit: pageSize)
          : _repo.partnerBookings(pid, status: bookings.status, offset: offset, limit: pageSize),
      status: status,
      more: more);

  Future<void> loadSettlements({bool more = false}) =>
      _load(settlements, (pid, offset) => _repo.partnerSettlements(pid, offset: offset, limit: pageSize), more: more);

  void _clearAvailability() {
    _availabilityGen++;
    availabilityProductId = null;
    availability = const [];
    availabilityItems = const [];
    availabilityLoading = false;
    availabilityError = null;
  }

  Future<void> loadAvailability(String productId) async {
    final pid = selectedId;
    if (pid == null) return;
    final gen = ++_availabilityGen;
    availabilityProductId = productId;
    availabilityLoading = true;
    availabilityError = null;
    _notify();
    try {
      final view = await _repo.partnerAvailability(pid, productId, days: 90);
      if (gen != _availabilityGen) return;
      availability = view.days;
      availabilityItems = view.items;
    } catch (e) {
      if (gen != _availabilityGen) return;
      availability = const [];
      availabilityItems = const [];
      availabilityError = describeApiErrorTh(e);
    }
    availabilityLoading = false;
    _notify();
  }

  /// Saves one day. Returns null on success, otherwise a Thai message for the person editing.
  Future<String?> updateAvailability(PartnerAvailabilityDay day, {int? quantityTotal, String? basePrice}) async {
    final pid = selectedId;
    if (pid == null) return 'ไม่พบร้านที่เลือก';
    try {
      final saved = await _repo.updatePartnerAvailability(pid, day.id, quantityTotal: quantityTotal, basePrice: basePrice);
      availability = [for (final a in availability) a.id == saved.id ? saved : a];
      _notify();
      return null;
    } catch (e) {
      return describeAvailabilityErrorTh(e);
    }
  }

  /// A short-lived browser link to Sabai's commission tax invoice of the selected partner (design 0006).
  Future<Uri> taxDocumentPrintLink(String documentId) {
    final pid = selectedId;
    if (pid == null) throw const ApiError(code: 'NOT_FOUND', message: 'no partner selected', status: 404);
    return _repo.taxDocumentPrintLink(documentId, partnerId: pid);
  }
}

extension PartnerAvailabilityActions on PartnerController {
  /// Opens sale days for one item and reloads the list. Returns (message, ok): a Thai summary or an error.
  Future<(String, bool)> openDays({required String itemId, required String from, required String to, required int quantityTotal, required String basePrice}) async {
    final pid = selectedId, prod = availabilityProductId;
    if (pid == null || prod == null) return ('ไม่พบร้านหรือสินค้าที่เลือก', false);
    try {
      final (created, skipped) = await _repo.openPartnerDays(pid, prod,
          inventoryItemId: itemId, from: from, to: to, quantityTotal: quantityTotal, basePrice: basePrice);
      await loadAvailability(prod);
      return (skipped == 0 ? 'เปิดขายเพิ่ม $created วัน' : 'เปิดขายเพิ่ม $created วัน (มีอยู่แล้ว $skipped วัน ไม่เปลี่ยน)', true);
    } catch (e) {
      return (describeAvailabilityErrorTh(e), false);
    }
  }

  /// Confirms (decline == null) or declines a paid booking. Returns null on success, otherwise a Thai message.
  Future<String?> actOnBooking(PartnerBooking b, {String? decline}) async {
    final pid = selectedId;
    if (pid == null) return 'ไม่พบร้านที่เลือก';
    try {
      if (decline == null) {
        await _repo.confirmPartnerBooking(pid, b.id);
      } else {
        await _repo.declinePartnerBooking(pid, b.id, decline);
      }
      final next = decline == null ? b.copyWith(status: 'CONFIRMED') : b.copyWith(declined: true);
      bookings.items = [for (final x in bookings.items) x.id == b.id ? next : x];
      memberships = [for (final m in memberships) m.partnerId == pid ? m.withToConfirm(m.bookingsToConfirm - 1) : m];
      _notify();
      return null;
    } catch (e) {
      if (e is ApiError && e.code == 'CONFLICT') return 'การจองนี้เปลี่ยนสถานะไปแล้ว ดึงรายการใหม่เพื่อดูสถานะล่าสุด';
      return describeApiErrorTh(e);
    }
  }

  /// Pauses or resumes an item. Returns null on success, otherwise a Thai message.
  Future<String?> setItemStatus(PartnerInventoryItem item, bool active) async {
    final pid = selectedId;
    if (pid == null) return 'ไม่พบร้านที่เลือก';
    try {
      final saved = await _repo.setPartnerItemStatus(pid, item.id, active ? 'ACTIVE' : 'PAUSED');
      availabilityItems = [for (final x in availabilityItems) x.id == saved.id ? saved : x];
      _notify();
      return null;
    } catch (e) {
      if (e is ApiError && e.code == 'CONFLICT') return 'รายการนี้ถูกยกเลิกถาวรแล้ว ติดต่อทีมงาน Sabai';
      return describeApiErrorTh(e);
    }
  }
}

/// The server's 409s for availability are about the day, not a booking: say which rule applied.
String describeAvailabilityErrorTh(Object e) {
  if (e is ApiError && e.code == 'CONFLICT') {
    if (e.message.contains('sold')) return 'จำนวนที่เปิดขายต้องไม่น้อยกว่าที่ขายไปแล้ว';
    if (e.message.contains('past')) return 'วันที่ผ่านไปแล้วแก้ไขไม่ได้';
  }
  return describeApiErrorTh(e);
}
