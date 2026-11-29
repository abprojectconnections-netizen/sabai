import 'package:flutter/foundation.dart';

import '../core/errors/api_error.dart';
import '../data/models/community_models.dart';
import '../data/models/models.dart';
import '../data/repositories/app_repository.dart';

/// App-wide state. Screens read it with `context.watch<AppState>()` and call its methods; they never touch the repository.
/// Every money figure shown here comes from the server.
class AppState extends ChangeNotifier {
  AppState(this.repository);

  final AppRepository repository;

  Session? session;

  /// What the user may do (from /me). Only decides which screens are offered; the server enforces every action.
  AccountInfo account = const AccountInfo();
  List<Listing> listings = const [];
  List<Booking> bookings = const [];
  Wallet wallet = const Wallet();

  bool booting = true;
  bool busy = false;

  /// Thai message for the last failed action; cleared by [clearError].
  String? error;

  bool get signedIn => session != null;

  Future<void> boot() async {
    booting = true;
    notifyListeners();
    try {
      listings = await repository.listings();
    } catch (e) {
      error = describeApiErrorTh(e);
    }
    booting = false;
    notifyListeners();
  }

  void clearError() {
    if (error == null) return;
    error = null;
    notifyListeners();
  }

  /// Runs [action], toggling [busy] and turning any failure into [error]. Returns true on success.
  Future<bool> _run(Future<void> Function() action) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
      return true;
    } catch (e) {
      error = describeApiErrorTh(e);
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> login(String email, String password) => _run(() async {
        session = await repository.login(email: email, password: password);
        await _loadPermissions();
        await _refreshAccount();
      });

  Future<bool> register(String email, String password, String displayName) =>
      _run(() async {
        session = await repository.register(
            email: email, password: password, displayName: displayName);
        await _loadPermissions();
        await _refreshAccount();
      });

  void logout() {
    repository.logout();
    session = null;
    account = const AccountInfo();
    bookings = const [];
    wallet = const Wallet();
    error = null;
    notifyListeners();
  }

  /// Best effort: if /me fails the user simply gets no staff screens; sign-in itself still succeeds.
  Future<void> _loadPermissions() async {
    try {
      account = await repository.accountInfo();
    } catch (_) {
      account = const AccountInfo();
    }
  }

  Future<void> _refreshAccount() async {
    final results = await Future.wait<Object>([repository.bookings(), repository.wallet()]);
    bookings = results[0] as List<Booking>;
    wallet = results[1] as Wallet;
  }

  Future<bool> refreshAccount() => _run(_refreshAccount);

  /// Books [quantity] units of [listing] on [serviceDate] (default: its next available date) and pays.
  /// On success [result] receives the server-reported outcome. A 409 from the booking means the day no longer has
  /// enough units: it is reported as SOLD_OUT so the customer is told to pick again.
  Future<CheckoutResult?> pay(Listing listing,
      {String? serviceDate, int quantity = 1, bool simulateFailure = false}) async {
    CheckoutResult? result;
    await _run(() async {
      try {
        result = await repository.pay(
            inventoryItemId: listing.id,
            serviceDate: serviceDate ?? listing.serviceDate,
            quantity: quantity,
            simulateFailure: simulateFailure);
      } on ApiError catch (e) {
        if (e.code == 'CONFLICT') {
          throw ApiError(code: 'SOLD_OUT', message: e.message, status: e.status, requestId: e.requestId);
        }
        rethrow;
      }
      await _refreshAccount();
    });
    return result;
  }

  Future<RefundResult?> requestRefund(Booking booking) async {
    RefundResult? result;
    await _run(() async {
      result = await repository.requestRefund(bookingId: booking.id);
      await _refreshAccount();
    });
    return result;
  }
}
