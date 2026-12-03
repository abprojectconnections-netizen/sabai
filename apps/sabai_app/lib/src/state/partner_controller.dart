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

  Future<void> loadBookings({String? status, bool more = false}) => _load(
      bookings, (pid, offset) => _repo.partnerBookings(pid, status: bookings.status, offset: offset, limit: pageSize),
      status: status, more: more);

  Future<void> loadSettlements({bool more = false}) =>
      _load(settlements, (pid, offset) => _repo.partnerSettlements(pid, offset: offset, limit: pageSize), more: more);

  void _clearAvailability() {
    _availabilityGen++;
    availabilityProductId = null;
    availability = const [];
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
      final days = await _repo.partnerAvailability(pid, productId);
      if (gen != _availabilityGen) return;
      availability = days;
    } catch (e) {
      if (gen != _availabilityGen) return;
      availability = const [];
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
}

/// The server's 409s for availability are about the day, not a booking: say which rule applied.
String describeAvailabilityErrorTh(Object e) {
  if (e is ApiError && e.code == 'CONFLICT') {
    if (e.message.contains('sold')) return 'จำนวนที่เปิดขายต้องไม่น้อยกว่าที่ขายไปแล้ว';
    if (e.message.contains('past')) return 'วันที่ผ่านไปแล้วแก้ไขไม่ได้';
  }
  return describeApiErrorTh(e);
}
