import '../../core/errors/api_error.dart';
import '../models/admin_models.dart';
import '../models/community_models.dart';
import '../models/engagement_models.dart';
import '../models/finance_models.dart';
import '../models/partner_models.dart';
import '../models/models.dart';
import '../models/staff_models.dart';
import '../models/support_models.dart';
import '../models/trip_models.dart';
import 'app_repository.dart';

/// Offline demo data. Checkout is a local simulation only: no money, no server.
class MockRepository implements AppRepository {
  MockRepository();

  final List<Booking> _bookings = [];
  num _balance = 0;
  final List<WalletTransaction> _ledger = [];
  bool _signedIn = false;
  int _seq = 0;

  static const List<Listing> _catalog = [
    Listing(
        id: 'mock-hotel-1',
        title: 'ล้านนา วิว รีสอร์ท',
        type: ListingType.hotel,
        location: 'นิมมานเหมินท์, เชียงใหม่',
        price: 1490,
        serviceDate: '2030-01-10'),
    Listing(
        id: 'mock-attr-1',
        title: 'วัดพระธาตุดอยสุเทพ',
        type: ListingType.attraction,
        location: 'ดอยสุเทพ, เชียงใหม่',
        price: 50,
        serviceDate: '2030-01-10'),
    Listing(
        id: 'mock-hotel-2',
        title: 'อันดามัน บีช วิลลา',
        type: ListingType.hotel,
        location: 'ป่าตอง, ภูเก็ต',
        price: 2350,
        serviceDate: ''),
    Listing(
        id: 'mock-flight-1',
        title: 'สายการบินตัวอย่าง A XA 214 BKK→CNX ออก 07:00 (เที่ยวบินจำลอง)',
        type: ListingType.flight,
        location: 'ตัวอย่างทัวร์แอนด์เทรเวล',
        price: 2210,
        serviceDate: '2030-01-10'),
    Listing(
        id: 'mock-flight-2',
        title: 'สายการบินตัวอย่าง C XC 581 BKK→HKT ออก 18:15 (เที่ยวบินจำลอง)',
        type: ListingType.flight,
        location: 'ตัวอย่างทัวร์แอนด์เทรเวล',
        price: 1980,
        serviceDate: '2030-01-11'),
  ];

  @override
  bool get isRealCheckout => false;

  @override
  bool get canSimulatePayment => true;

  @override
  Future<List<Listing>> listings() async => _catalog;

  @override
  Future<BookingStatusSnapshot> bookingStatus(String bookingId) async {
    final b = _bookings.firstWhere((x) => x.id == bookingId,
        orElse: () => throw const ApiError(code: 'NOT_FOUND', message: 'booking not found', status: 404));
    return BookingStatusSnapshot(status: b.serverStatus, bookingCode: b.code, payableTotal: b.amount);
  }

  /// Simulated stock per "itemId|date": 7 days from the item's next available date, 5 units a day, and the third
  /// day sold out so the calendar shows a full day. A booking takes units at creation (like the server's hold).
  final Map<String, int> _stock = {};
  static const _demoDays = 7;
  static const _demoUnitsPerDay = 5;

  List<String> _demoDates(Listing l) {
    if (!l.isAvailable) return const [];
    final start = DateTime.parse(l.serviceDate);
    return [for (var i = 0; i < _demoDays; i++) start.add(Duration(days: i)).toIso8601String().substring(0, 10)];
  }

  int _remaining(Listing l, String date) {
    final dates = _demoDates(l);
    final i = dates.indexOf(date);
    if (i < 0) return -1; // not on sale that day
    return _stock.putIfAbsent('${l.id}|$date', () => i == 2 ? 0 : _demoUnitsPerDay);
  }

  @override
  Future<List<AvailabilityDay>> availability(String itemId, {String from = '', String to = ''}) async {
    final l = _catalog.firstWhere(
      (x) => x.id == itemId,
      orElse: () => throw const ApiError(code: 'NOT_FOUND', message: 'item not found or not bookable', status: 404),
    );
    return [
      for (final d in _demoDates(l))
        if ((from.isEmpty || d.compareTo(from) >= 0) && (to.isEmpty || d.compareTo(to) <= 0))
          AvailabilityDay(date: d, remaining: _remaining(l, d), price: l.price),
    ];
  }

  @override
  Future<Session> login(
      {required String email, required String password}) async {
    if (!email.contains('@') || password.length < 8) {
      throw const ApiError(code: 'UNAUTHORIZED', message: 'invalid credentials');
    }
    _signedIn = true;
    _email = email.trim().toLowerCase();
    _welcome();
    return Session(
        accessToken: 'mock-token', userId: 'mock-user', email: email, displayName: 'ผู้ใช้ทดลอง');
  }

  @override
  Future<Session> register(
      {required String email,
      required String password,
      required String displayName}) async {
    if (!email.contains('@') || password.length < 8 || displayName.trim().isEmpty) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'invalid input');
    }
    _signedIn = true;
    _email = email.trim().toLowerCase();
    _welcome();
    return Session(
        accessToken: 'mock-token', userId: 'mock-user', email: email, displayName: displayName);
  }

  @override
  void logout() {
    _signedIn = false;
    _email = '';
    _trips.clear();
    _notifications.clear();
    _reviews.clear();
    _bookings.clear();
    _ledger.clear();
    _balance = 0;
  }

  void _requireSignIn() {
    if (!_signedIn) {
      throw const ApiError(code: 'UNAUTHORIZED', message: 'sign in required', status: 401);
    }
  }

  @override
  Future<List<Booking>> bookings() async {
    _requireSignIn();
    return List.unmodifiable(_bookings);
  }

  @override
  Future<Wallet> wallet() async {
    _requireSignIn();
    return Wallet(balance: _balance, transactions: List.unmodifiable(_ledger));
  }

  @override
  Future<CheckoutResult> pay({
    required String inventoryItemId,
    required String serviceDate,
    int quantity = 1,
    String method = 'PROMPTPAY_QR',
    bool simulateFailure = false,
  }) async {
    _requireSignIn();
    final item = _catalog.firstWhere(
      (l) => l.id == inventoryItemId,
      orElse: () => throw const ApiError(code: 'NOT_FOUND', message: 'item'),
    );
    if (quantity < 1 || quantity > AvailabilityDay.maxPerBooking) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'quantity must be 1-20', status: 400);
    }
    // Same rule as the server: never sell more than is left for that day.
    final left = _remaining(item, serviceDate);
    if (left < quantity) {
      throw const ApiError(code: 'CONFLICT', message: 'not enough availability', status: 409);
    }
    _stock['${item.id}|$serviceDate'] = left - quantity;
    _seq += 1;
    final code = 'MOCK-${_seq.toString().padLeft(4, '0')}';
    if (simulateFailure) {
      // Like the real server: the booking exists but stays unpaid.
      _bookings.insert(
          0,
          Booking(
              id: 'mock-booking-$_seq',
              code: code,
              title: item.title,
              amount: item.price * quantity,
              status: BookingStatus.pending,
              serverStatus: 'PENDING_PAYMENT',
              date: serviceDate));
      return CheckoutResult(
          bookingId: 'mock-booking-$_seq',
          bookingCode: code,
          status: 'PENDING_PAYMENT',
          payableTotal: item.price * quantity,
          paymentStatus: 'FAILED');
    }
    _bookings.insert(
        0,
        Booking(
            id: 'mock-booking-$_seq',
            code: code,
            title: item.title,
            amount: item.price * quantity,
            status: BookingStatus.confirmed,
            serverStatus: 'CONFIRMED',
            date: serviceDate));
    return CheckoutResult(
        bookingId: 'mock-booking-$_seq',
        bookingCode: code,
        status: 'CONFIRMED',
        payableTotal: item.price * quantity,
        paymentStatus: 'SUCCEEDED');
  }

  @override
  Future<RefundResult> requestRefund(
      {required String bookingId, String method = 'ORIGINAL_METHOD'}) async {
    _requireSignIn();
    final i = _bookings.indexWhere((b) => b.id == bookingId);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'booking');
    final b = _bookings[i];
    // Owner decision 2026-12-07: no automatic approval; every refund waits for a person.
    return RefundResult(
        id: 'mock-refund-$bookingId',
        status: 'UNDER_REVIEW',
        calculatedAmount: b.amount,
        autoApproved: false);
  }

  // ---- Trips (in memory) ----
  final List<Trip> _trips = [];

  Trip _find(String id) => _trips.firstWhere(
        (t) => t.id == id,
        orElse: () => throw const ApiError(code: 'NOT_FOUND', message: 'trip', status: 404),
      );

  @override
  Future<List<Trip>> trips() async {
    _requireSignIn();
    return _trips.map((t) => Trip(id: t.id, name: t.name, startDate: t.startDate, endDate: t.endDate, status: t.status)).toList();
  }

  @override
  Future<Trip> trip(String id) async {
    _requireSignIn();
    return _find(id);
  }

  @override
  Future<Trip> createTrip({required String name, String startDate = '', String endDate = ''}) async {
    _requireSignIn();
    if (name.trim().isEmpty) throw const ApiError(code: 'VALIDATION_ERROR', message: 'trip name is required');
    if (startDate.isNotEmpty && endDate.isNotEmpty && endDate.compareTo(startDate) < 0) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'end date must not be before start date');
    }
    _seq += 1;
    final t = Trip(id: 'mock-trip-$_seq', name: name.trim(), startDate: startDate, endDate: endDate);
    _trips.insert(0, t);
    return t;
  }

  @override
  Future<void> deleteTrip(String id) async {
    _requireSignIn();
    _trips.remove(_find(id));
  }

  @override
  Future<Activity> addActivity({
    required String tripId,
    required String title,
    required String date,
    String startTime = '',
    String endTime = '',
  }) async {
    _requireSignIn();
    final t = _find(tripId);
    if (title.trim().isEmpty) throw const ApiError(code: 'VALIDATION_ERROR', message: 'title is required');
    if (endTime.isNotEmpty && startTime.isEmpty) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'start_time is required when end_time is set');
    }
    _seq += 1;
    final a = Activity(id: 'mock-act-$_seq', title: title.trim(), startTime: startTime, endTime: endTime);
    final days = [...t.days];
    final i = days.indexWhere((d) => d.date == date);
    if (i >= 0) {
      days[i] = TripDay(id: days[i].id, date: date, dayNumber: days[i].dayNumber, activities: [...days[i].activities, a]);
    } else {
      days.add(TripDay(id: 'mock-day-$_seq', date: date, dayNumber: 0, activities: [a]));
    }
    days.sort((x, y) => x.date.compareTo(y.date));
    final numbered = [
      for (var k = 0; k < days.length; k++)
        TripDay(id: days[k].id, date: days[k].date, dayNumber: k + 1, activities: days[k].activities),
    ];
    _trips[_trips.indexOf(t)] = Trip(
        id: t.id, name: t.name, startDate: t.startDate, endDate: t.endDate, status: t.status, days: numbered);
    return a;
  }

  @override
  Future<void> removeActivity({required String tripId, required String activityId}) async {
    _requireSignIn();
    final t = _find(tripId);
    final days = [
      for (final d in t.days)
        TripDay(id: d.id, date: d.date, dayNumber: d.dayNumber, activities: d.activities.where((a) => a.id != activityId).toList()),
    ];
    _trips[_trips.indexOf(t)] = Trip(
        id: t.id, name: t.name, startDate: t.startDate, endDate: t.endDate, status: t.status, days: days);
  }

  // ---- Notifications and reviews (in memory) ----
  final List<AppNotification> _notifications = [];
  final List<Review> _reviews = [];

  void _welcome() {
    if (_notifications.isNotEmpty) return;
    _notifications.add(const AppNotification(
        id: 'mock-n-1',
        type: 'system',
        title: 'ยินดีต้อนรับสู่ Sabai',
        body: 'นี่คือข้อมูลทดลองในโหมดออฟไลน์',
        read: false,
        date: '2030-01-01'));
  }

  @override
  Future<NotificationsPage> notifications() async {
    _requireSignIn();
    return NotificationsPage(
      items: List.unmodifiable(_notifications),
      unreadCount: _notifications.where((n) => !n.read).length,
    );
  }

  @override
  Future<void> markNotificationRead(String id) async {
    _requireSignIn();
    final i = _notifications.indexWhere((n) => n.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'notification', status: 404);
    _notifications[i] = _notifications[i].copyWith(read: true);
  }

  @override
  Future<void> markAllNotificationsRead() async {
    _requireSignIn();
    for (var i = 0; i < _notifications.length; i++) {
      _notifications[i] = _notifications[i].copyWith(read: true);
    }
  }

  @override
  Future<List<Review>> myReviews() async {
    _requireSignIn();
    return List.unmodifiable(_reviews);
  }

  @override
  Future<Review> createReview({
    required String subjectType,
    required String subjectId,
    required double rating,
    String body = '',
  }) async {
    _requireSignIn();
    if (rating < 1 || rating > 5 || (rating * 2) % 1 != 0) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'rating must be between 1 and 5 in steps of 0.5');
    }
    if (_reviews.any((r) => r.subjectType == subjectType && r.subjectId == subjectId)) {
      throw const ApiError(code: 'CONFLICT', message: 'already reviewed', status: 409);
    }
    _seq += 1;
    final r = Review(
        id: 'mock-review-$_seq', subjectType: subjectType, subjectId: subjectId, rating: rating, body: body.trim(), date: '2030-01-01');
    _reviews.insert(0, r);
    return r;
  }

  @override
  Future<void> deleteReview(String id) async {
    _requireSignIn();
    final i = _reviews.indexWhere((r) => r.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'review', status: 404);
    _reviews.removeAt(i);
  }

  final List<CommunityPost> _posts = [
    const CommunityPost(
        id: 'mock-post-seed',
        body: 'แนะนำคาเฟ่ริมน้ำที่เชียงใหม่ บรรยากาศดีมาก (ตัวอย่างข้อมูลออฟไลน์)',
        authorName: 'สมาชิกตัวอย่าง',
        date: '2030-01-01',
        mine: false,
        tags: ['คาเฟ่']),
  ];
  final Set<String> _reportedPosts = {};
  final Set<String> _savedCoupons = {};

  @override
  Future<List<CommunityPost>> communityFeed() async {
    _requireSignIn();
    return List.unmodifiable(_posts.where((p) => !_reportedPosts.contains(p.id)));
  }

  @override
  Future<CommunityPost> createPost(String body) async {
    _requireSignIn();
    final text = body.trim();
    if (text.isEmpty || text.runes.length > 1000) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'body must be 1-1000 characters');
    }
    _seq += 1;
    final p = CommunityPost(id: 'mock-post-$_seq', body: text, authorName: 'ฉัน', date: '2030-01-01', mine: true);
    _posts.insert(0, p);
    return p;
  }

  @override
  Future<void> deletePost(String id) async {
    _requireSignIn();
    final i = _posts.indexWhere((p) => p.id == id && p.mine);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'post', status: 404);
    _posts.removeAt(i);
  }

  @override
  Future<void> reportPost({required String id, required String reason, String detail = ''}) async {
    _requireSignIn();
    if (!communityReportReasons.contains(reason)) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'unknown reason');
    }
    final i = _posts.indexWhere((p) => p.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'post', status: 404);
    if (_posts[i].mine) throw const ApiError(code: 'VALIDATION_ERROR', message: 'cannot report your own post');
    _reportedPosts.add(id);
  }

  static const Map<String, SavedCoupon> _couponCatalog = {
    'SABAI10': SavedCoupon(
        code: 'SABAI10',
        title: 'ส่วนลดตัวอย่าง',
        discountType: 'PERCENT',
        value: '10.00',
        validFrom: '2030-01-01',
        validUntil: '2030-12-31',
        state: 'ACTIVE'),
    'OLD10': SavedCoupon(
        code: 'OLD10',
        title: 'คูปองหมดอายุ',
        discountType: 'FIXED',
        value: '100.00',
        validFrom: '2020-01-01',
        validUntil: '2020-12-31',
        state: 'EXPIRED'),
  };

  @override
  Future<void> claimCoupon(String code) async {
    _requireSignIn();
    final key = code.trim().toUpperCase();
    if (key.isEmpty || key.length > 40) throw const ApiError(code: 'VALIDATION_ERROR', message: 'invalid code');
    final c = _couponCatalog[key];
    if (c == null) throw const ApiError(code: 'NOT_FOUND', message: 'coupon', status: 404);
    if (!c.isActive) throw const ApiError(code: 'CONFLICT', message: 'coupon is not claimable', status: 409);
    if (!_savedCoupons.add(key)) throw const ApiError(code: 'CONFLICT', message: 'already saved', status: 409);
  }

  @override
  Future<List<SavedCoupon>> myCoupons() async {
    _requireSignIn();
    return _savedCoupons.map((k) => _couponCatalog[k]!).toList();
  }

  String _email = '';
  final List<ReportedPost> _queue = [
    const ReportedPost(
        id: 'mock-report-1',
        body: 'โปรโมชันสุดคุ้ม ทักไลน์ด่วน (ตัวอย่างข้อมูลออฟไลน์)',
        authorName: 'สมาชิกตัวอย่าง',
        date: '2030-01-01',
        reportCount: 2,
        reasons: ['ABUSE', 'SPAM']),
    const ReportedPost(
        id: 'mock-report-2',
        body: 'ร้านนี้ราคาแพงเกินจริงทุกอย่าง (ตัวอย่างข้อมูลออฟไลน์)',
        authorName: 'สมาชิกตัวอย่าง',
        date: '2030-01-02',
        reportCount: 1,
        reasons: ['MISLEADING']),
  ];

  /// In the offline mock, an address starting with "staff@" simulates a Staff member (moderation and all work queues), "officer@" a Booking Officer (bookings and disputes), "admin@" a System Admin, "auditor@" an Auditor, "refund@" a Refund Officer (limit 5,000), "finance@" a Finance Manager (refunds, settlements) and
/// "partner@" / "partner-admin@" / "partner-finance@" the owner / admin / finance person of a demo partner.
  @override
  Future<AccountInfo> accountInfo() async {
    _requireSignIn();
    return _account();
  }

  AccountInfo _account() {
    if (_email.startsWith('staff@')) {
      return const AccountInfo(roles: ['STAFF'], permissions: ['portal.read', 'support.manage', 'booking.manage', 'partner.review', 'refund.initiate']);
    }
    if (_email.startsWith('officer@')) {
      return const AccountInfo(roles: ['BOOKING_OFFICER'], permissions: ['portal.read', 'booking.manage', 'support.manage', 'refund.initiate']);
    }
    if (_email.startsWith('admin@')) {
      return const AccountInfo(roles: ['ADMIN'], permissions: ['user.manage', 'config.manage', 'role.request', 'role.approve']);
    }
    if (_email.startsWith('auditor@')) return const AccountInfo(roles: ['AUDITOR'], permissions: ['audit.read', 'portal.read']);
    // partner people: partner@ owns the demo partner, partner-admin@ and partner-finance@ are its members
    if (_email.startsWith('partner@')) {
      return const AccountInfo(roles: ['PARTNER'], permissions: ['partner.manage.own', 'settlement.read.own']);
    }
    if (_email.startsWith('partner-admin@')) return const AccountInfo(roles: ['PARTNER_ADMIN'], permissions: ['partner.manage.own']);
    if (_email.startsWith('partner-finance@')) return const AccountInfo(roles: ['PARTNER_FINANCE'], permissions: ['settlement.read.own']);
    if (_email.startsWith('refund@')) {
      return const AccountInfo(roles: ['REFUND_OFFICER'], permissions: ['portal.read', 'refund.review', 'refund.approve']);
    }
    if (_email.startsWith('finance@')) {
      return const AccountInfo(
          roles: ['FINANCE_MANAGER'],
          permissions: ['portal.read', 'refund.review', 'refund.approve', 'settlement.review', 'settlement.approve', 'legal_entity.manage', 'tax_document.issue']);
    }
    return const AccountInfo(roles: ['CUSTOMER']);
  }

  @override
  Future<List<ReportedPost>> reportedPosts() async {
    _requireSignIn();
    if (!_email.startsWith('staff@')) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    return List.unmodifiable(_queue);
  }

  @override
  Future<void> moderatePost({required String id, required String action, String note = ''}) async {
    _requireSignIn();
    if (!_email.startsWith('staff@')) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    if (action != 'remove' && action != 'dismiss') {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'unknown moderation action');
    }
    final i = _queue.indexWhere((p) => p.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'post', status: 404);
    _queue.removeAt(i);
  }

  // ---- Staff work queues (offline fixtures; same transition rules as the backend) ----

  static const _bookingTransitions = <String, List<String>>{'PENDING': ['CONFIRMED', 'CANCELLED'], 'CONFIRMED': ['CANCELLED']};
  static const _disputeTransitions = <String, List<String>>{'OPEN': ['IN_REVIEW'], 'IN_REVIEW': ['RESOLVED', 'REJECTED']};
  static const _partnerTransitions = <String, List<String>>{'PENDING': ['APPROVED', 'REJECTED'], 'APPROVED': ['SUSPENDED'], 'SUSPENDED': ['APPROVED']};

  QueueBooking _qb(String id, String code, String status, String total, String email) => QueueBooking(
      id: id, code: code, status: status, currency: 'THB', total: total, customerEmail: email, createdAt: '2030-01-08T09:00:00Z', nextStatuses: _bookingTransitions[status] ?? const []);

  QueueDispute _qd(String id, String bookingId, String code, String reason, String description, String status, String by,
          {String bookingStatus = 'CONFIRMED', String total = '1800.00', String partner = 'ทัวร์เกาะสวย', String refundStatus = ''}) =>
      QueueDispute(
          id: id, bookingId: bookingId, bookingCode: code, reason: reason, description: description, status: status, openedBy: by, createdAt: '2030-01-09T09:00:00Z',
          nextStatuses: _disputeTransitions[status] ?? const [], bookingStatus: bookingStatus, bookingTotal: total, partnerName: partner, refundStatus: refundStatus);

  QueuePartner _qp(String id, String name, String status, String owner, {String risk = 'MEDIUM'}) => QueuePartner(
      id: id,
      legalName: name,
      status: status,
      ownerEmail: owner,
      createdAt: '2030-01-07T09:00:00Z',
      nextStatuses: _partnerTransitions[status] ?? const [],
      riskLevel: risk);

  late final List<QueueBooking> _queueBookings = [
    _qb('mock-qb-1', 'SB-1001', 'PENDING', '3200.00', 'somchai@example.com'),
    _qb('mock-qb-2', 'SB-1002', 'CONFIRMED', '1800.00', 'mali@example.com'),
    _qb('mock-qb-3', 'SB-1003', 'PAID', '5400.00', 'somchai@example.com'),
  ];
  late final List<QueueDispute> _queueDisputes = [
    _qd('mock-qd-1', 'mock-qb-2', 'SB-1002', 'NO_SHOW', 'ลูกค้าแจ้งว่าไม่มีผู้รับที่จุดนัดพบ', 'OPEN', 'staff@example.com'),
    _qd('mock-qd-pd', 'mock-qb-3', 'SB-1003', QueueDispute.partnerDeclined, 'เรือเสีย ออกทริปวันนั้นไม่ได้', 'OPEN', 'partner@example.com',
        bookingStatus: 'PAID', total: '5400.00'),
  ];
  late final List<QueuePartner> _queuePartners = [
    _qp('mock-qp-1', 'ร้านอาหารริมทะเล', 'PENDING', 'owner1@example.com'),
    _qp('mock-qp-2', 'ทัวร์เกาะสวย', 'APPROVED', 'owner2@example.com'),
  ];

  void _requirePerm(String permission) {
    _requireSignIn();
    if (!_account().permissions.contains(permission)) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
  }

  StaffPage<T> _page<T>(List<T> all, int offset, int limit) {
    final end = offset + limit > all.length ? all.length : offset + limit;
    return StaffPage(items: offset >= all.length ? <T>[] : all.sublist(offset, end), total: all.length);
  }

  @override
  Future<StaffPage<QueueBooking>> staffBookings({String status = '', String query = '', int offset = 0, int limit = 20}) async {
    _requirePerm('booking.manage');
    final q = query.trim().toLowerCase();
    return _page(_queueBookings.where((b) => (status.isEmpty || b.status == status) && (q.isEmpty || b.code.toLowerCase().contains(q))).toList(), offset, limit);
  }

  @override
  Future<StaffPage<QueueDispute>> staffDisputes({String status = '', String reason = '', int offset = 0, int limit = 20}) async {
    _requirePerm('support.manage');
    return _page(_queueDisputes.where((d) => (status.isEmpty || d.status == status) && (reason.isEmpty || d.reason == reason)).toList(), offset, limit);
  }

  @override
  Future<StaffPage<QueuePartner>> staffPartners({String status = '', int offset = 0, int limit = 20}) async {
    _requirePerm('partner.review');
    return _page(_queuePartners.where((p) => status.isEmpty || p.status == status).toList(), offset, limit);
  }

  /// Applies the same rule as the server: the target must be allowed from the current status, otherwise CONFLICT.
  String _nextStatus(Map<String, List<String>> rules, String from, String to) {
    if (!rules.values.any((targets) => targets.contains(to))) throw const ApiError(code: 'VALIDATION_ERROR', message: 'invalid status');
    if (!(rules[from] ?? const <String>[]).contains(to)) throw const ApiError(code: 'CONFLICT', message: 'status change is not allowed from the current status', status: 409);
    return to;
  }

  @override
  Future<void> changeBookingStatus({required String id, required String to, String note = ''}) async {
    _requirePerm('booking.manage');
    final i = _queueBookings.indexWhere((b) => b.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'booking', status: 404);
    final b = _queueBookings[i];
    _queueBookings[i] = _qb(b.id, b.code, _nextStatus(_bookingTransitions, b.status, to), b.total, b.customerEmail);
  }

  static const _ticketTransitions = <String, List<String>>{
    'OPEN': ['IN_PROGRESS', 'CLOSED'],
    'IN_PROGRESS': ['RESOLVED', 'CLOSED'],
    'RESOLVED': ['IN_PROGRESS', 'CLOSED'],
  };

  QueueTicket _qt(_MockTicket t) => QueueTicket(
        id: t.id,
        subject: t.subject,
        category: t.category,
        status: t.status,
        customerEmail: t.owner,
        priority: 'NORMAL',
        assignedStaffId: t.assignedTo,
        createdAt: '2030-01-10T00:00:00Z',
        messageCount: t.messages.length,
        nextStatuses: _ticketTransitions[t.status] ?? const [],
      );

  _MockTicket _anyTicket(String id) {
    _requirePerm('support.manage');
    final i = _tickets.indexWhere((t) => t.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'ticket not found', status: 404);
    return _tickets[i];
  }

  @override
  Future<StaffPage<QueueTicket>> staffTickets({String status = '', int offset = 0, int limit = 20}) async {
    _requirePerm('support.manage');
    final rows = _tickets.where((t) => status.isEmpty || t.status == status).toList();
    // Same order as the server: tickets that still need work first (oldest first), closed ones last.
    final ordered = [...rows.where((t) => t.status != 'CLOSED'), ...rows.where((t) => t.status == 'CLOSED')];
    return _page(ordered.map(_qt).toList(), offset, limit);
  }

  @override
  Future<StaffTicketDetail> staffTicket(String id) async {
    final t = _anyTicket(id);
    return StaffTicketDetail(ticket: _qt(t), description: t.description, messages: List.of(t.messages));
  }

  @override
  Future<void> replyAsStaff({required String id, required String body}) async {
    final t = _anyTicket(id);
    final b = body.trim();
    if (b.isEmpty || b.runes.length > 2000) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'body must be 1 to 2000 characters');
    }
    if (t.status == 'CLOSED') throw const ApiError(code: 'CONFLICT', message: 'this ticket is closed', status: 409);
    t.messages.add(SupportMessage(id: '${t.id}-m${t.messages.length + 1}', authorKind: 'STAFF', body: b, createdAt: '2030-01-10T00:00:00Z'));
    if (t.status == 'OPEN') t.status = 'IN_PROGRESS';
    if (t.assignedTo.isEmpty) t.assignedTo = _email;
  }

  @override
  Future<void> changeTicketStatus({required String id, required String to, String note = ''}) async {
    final t = _anyTicket(id);
    t.status = _nextStatus(_ticketTransitions, t.status, to);
  }

  @override
  Future<({String id, String amount})> openPartnerDeclineRefund(String disputeId) async {
    _requirePerm('refund.initiate');
    final i = _queueDisputes.indexWhere((d) => d.id == disputeId);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'dispute', status: 404);
    final d = _queueDisputes[i];
    if (!d.canOpenPartnerDeclineRefund) throw const ApiError(code: 'CONFLICT', message: 'only an open PARTNER_DECLINED dispute can open this refund', status: 409);
    _queueDisputes[i] = _qd(d.id, d.bookingId, d.bookingCode, d.reason, d.description, 'IN_REVIEW', d.openedBy,
        bookingStatus: d.bookingStatus, total: d.bookingTotal, partner: d.partnerName, refundStatus: 'UNDER_REVIEW');
    return _mockDeclineRefunds[disputeId] = (id: 'mock-pdr-${_mockDeclineRefunds.length + 1}', amount: d.bookingTotal);
  }

  final Map<String, ({String id, String amount})> _mockDeclineRefunds = {};

  @override
  Future<void> changeDisputeStatus({required String id, required String to, String note = ''}) async {
    _requirePerm('support.manage');
    final i = _queueDisputes.indexWhere((d) => d.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'dispute', status: 404);
    final d = _queueDisputes[i];
    _queueDisputes[i] = _qd(d.id, d.bookingId, d.bookingCode, d.reason, d.description, _nextStatus(_disputeTransitions, d.status, to), d.openedBy);
  }

  @override
  Future<void> changePartnerStatus({required String id, required String to, String note = ''}) async {
    _requirePerm('partner.review');
    final i = _queuePartners.indexWhere((p) => p.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'partner', status: 404);
    final p = _queuePartners[i];
    _queuePartners[i] = _qp(p.id, p.legalName, _nextStatus(_partnerTransitions, p.status, to), p.ownerEmail, risk: p.riskLevel);
  }

  @override
  Future<void> setPartnerRiskLevel({required String id, required String level, required String reason}) async {
    _requirePerm('partner.review');
    if (!const {'LOW', 'MEDIUM', 'HIGH'}.contains(level) || reason.trim().length < 3 || reason.trim().length > 255) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'risk_level and a reason (3-255 characters) are required', status: 400);
    }
    final i = _queuePartners.indexWhere((p) => p.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'partner', status: 404);
    final p = _queuePartners[i];
    _queuePartners[i] = _qp(p.id, p.legalName, p.status, p.ownerEmail, risk: level);
  }

  @override
  Future<void> openDispute({required String bookingId, required String reason, String description = ''}) async {
    _requirePerm('support.manage');
    if (reason.trim().isEmpty || reason.trim().length > 100) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'reason is required (max 100 characters)');
    }
    final b = _queueBookings.where((x) => x.id == bookingId).toList();
    if (b.isEmpty) throw const ApiError(code: 'NOT_FOUND', message: 'booking', status: 404);
    _queueDisputes.insert(0, _qd('mock-qd-${_queueDisputes.where((d) => !d.isPartnerDeclined).length + 1}', b.first.id, b.first.code, reason.trim(), description.trim(), 'OPEN', _email));
  }

  // ---- Admin console (offline fixtures; the real rules live in the backend) ----

  final List<AdminUser> _adminUsers = [
    const AdminUser(id: 'mock-admin', email: 'admin@example.com', status: 'ACTIVE', roles: ['ADMIN', 'CUSTOMER'], createdAt: '2030-01-01T00:00:00Z', lastLoginAt: '2030-01-09T08:00:00Z'),
    const AdminUser(id: 'mock-user-1', email: 'somchai@example.com', status: 'ACTIVE', roles: ['CUSTOMER'], createdAt: '2030-01-02T00:00:00Z', lastLoginAt: '2030-01-08T10:30:00Z', displayName: 'สมชาย ใจดี'),
    const AdminUser(id: 'mock-user-2', email: 'mali@example.com', status: 'ACTIVE', roles: ['CUSTOMER', 'PARTNER'], createdAt: '2030-01-03T00:00:00Z', displayName: 'มาลี รักเที่ยว', pendingRoles: ['PARTNER_FINANCE']),
    const AdminUser(id: 'mock-user-3', email: 'banned@example.com', status: 'SUSPENDED', roles: ['CUSTOMER'], createdAt: '2030-01-04T00:00:00Z'),
  ];

  final List<AuditEntry> _auditLog = [
    const AuditEntry(
        id: 'mock-audit-1',
        createdAt: '2030-01-05T09:00:00Z',
        actorEmail: 'admin@example.com',
        action: 'user.status.changed',
        subjectType: 'user',
        subjectId: 'mock-user-3',
        before: {'status': 'ACTIVE'},
        after: {'status': 'SUSPENDED', 'reason': 'โพสต์สแปมซ้ำ'}),
  ];

  void _requireAdmin() {
    _requireSignIn();
    if (!_email.startsWith('admin@')) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
  }

  @override
  Future<DashboardStats> adminDashboard() async {
    _requireSignIn();
    if (!(_email.startsWith('admin@') || _email.startsWith('auditor@') || _email.startsWith('staff@'))) {
      throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    }
    return DashboardStats(
      usersTotal: _adminUsers.length,
      usersActive: _adminUsers.where((u) => !u.suspended).length,
      usersSuspended: _adminUsers.where((u) => u.suspended).length,
      usersNew7: 2,
      bookingsByStatus: const {'CONFIRMED': 3, 'PENDING': 1},
      bookingsNew7: 2,
      paymentsByStatus: const {'SUCCEEDED': 3},
      queues: {'community_reports_open': _queue.length, 'tickets_open': 0, 'disputes_open': 0, 'refunds_open': 0, 'partners_pending': 0, 'role_requests_pending': 1},
    );
  }

  /// Demo data: one failed refund waiting for a retry, everything else clear. Same rule as the server
  /// (refund.approve, settlement.review or audit.read): the auditor may look, the System Admin may not.
  @override
  Future<OpsAlerts> adminOpsAlerts() async {
    _requireSignIn();
    if (!_account().canViewOpsAlerts) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    const clear = ['LATE_PAYMENT_NOT_REFUNDED', 'REFUND_STUCK_AT_PSP', 'WEBHOOKS_REJECTED_24H', 'HOLDS_NOT_RELEASED'];
    final failed = _mockRefundRetried
        ? const OpsAlert(code: 'REFUND_FAILED_AWAITING_RETRY', severity: 'high', count: 0, action: '')
        : const OpsAlert(code: 'REFUND_FAILED_AWAITING_RETRY', severity: 'high', count: 1,
            action: 'การคืนเงินล้มเหลวที่ผู้ให้บริการชำระเงิน แก้สาเหตุแล้วกดคืนเงินอีกครั้ง',
            items: [{'refund_id': 'mock-refund-1', 'booking_id': 'mock-booking-1', 'amount': '1490.00', 'since': '2030-01-10T09:00:00Z'}]);
    return OpsAlerts(alerts: [failed, for (final c in clear) OpsAlert(code: c, severity: 'medium', count: 0, action: '')]);
  }

  bool _mockRefundRetried = false;

  // ---- partner portal (same scoping as the server: owner/admin manage, owner/finance see settlements) ----

  static const _mockPartnerId = 'mock-partner-1';

  PartnerMembership? _mockMembership() {
    final role = _email.startsWith('partner@')
        ? 'OWNER'
        : _email.startsWith('partner-admin@')
            ? 'PARTNER_ADMIN'
            : _email.startsWith('partner-finance@')
                ? 'PARTNER_FINANCE'
                : null;
    if (role == null) return null;
    return PartnerMembership(
      partnerId: _mockPartnerId,
      legalName: 'ตัวอย่างทัวร์แอนด์เทรเวล (ข้อมูลทดสอบ)',
      status: 'APPROVED',
      memberRole: role,
      canManage: role != 'PARTNER_FINANCE',
      canFinance: role != 'PARTNER_ADMIN',
    );
  }

  PartnerMembership _partnerScope(String partnerId, bool Function(PartnerMembership) need) {
    _requireSignIn();
    if (!_account().isPartnerUser) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    final m = _mockMembership();
    if (m == null || m.partnerId != partnerId || !need(m)) throw const ApiError(code: 'NOT_FOUND', message: 'partner not found', status: 404);
    return m;
  }

  @override
  Future<List<PartnerMembership>> partnerMemberships() async {
    _requireSignIn();
    if (!_account().isPartnerUser) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    final m = _mockMembership();
    if (m == null) return const [];
    return [m.canManage ? m.withToConfirm(_mockPartnerBookings.where((b) => b.actionable).length) : m];
  }

  @override
  Future<StaffPage<PartnerProduct>> partnerProducts(String partnerId, {int offset = 0, int limit = 20}) async {
    _partnerScope(partnerId, (m) => m.canManage);
    return _page(const [
      PartnerProduct(id: 'mock-sp-1', title: 'ทัวร์เกาะพีพีเต็มวัน', category: 'TOUR', confirmationMode: 'INSTANT', priceFrom: '1490.00', next30Remaining: 312, next30Sold: 18),
      PartnerProduct(id: 'mock-sp-2', title: 'รถรับส่งสนามบินภูเก็ต', category: 'TRANSFER', confirmationMode: 'MANUAL', priceFrom: '650.00', next30Remaining: 85, next30Sold: 5),
    ], offset, limit);
  }

  @override
  Future<StaffPage<PartnerBooking>> partnerBookings(String partnerId, {String status = '', bool toConfirm = false, int offset = 0, int limit = 20}) async {
    _partnerScope(partnerId, (m) => m.canManage);
    return _page([for (final b in _mockPartnerBookings) if ((status.isEmpty || b.status == status) && (!toConfirm || b.actionable)) b], offset, limit);
  }

  final List<PartnerBooking> _mockPartnerBookings = [
    const PartnerBooking(id: 'mock-pb-1', code: 'SB-24030', status: 'CONFIRMED', title: 'ทัวร์เกาะพีพีเต็มวัน', serviceDate: '2030-02-14', quantity: 2, totalAmount: '2980.00', customerFirstName: 'สมชาย', createdAt: '2030-01-12T04:00:00Z'),
    const PartnerBooking(id: 'mock-pb-2', code: 'SB-24031', status: 'PAID', title: 'รถรับส่งสนามบินภูเก็ต', serviceDate: '2030-02-15', quantity: 1, totalAmount: '650.00', customerFirstName: 'มาลี', createdAt: '2030-01-12T06:30:00Z'),
    const PartnerBooking(id: 'mock-pb-3', code: 'SB-23990', status: 'CANCELLED', title: 'ทัวร์เกาะพีพีเต็มวัน', serviceDate: '2030-01-20', quantity: 3, totalAmount: '4470.00', customerFirstName: 'อนันต์', createdAt: '2030-01-05T02:10:00Z'),
    const PartnerBooking(id: 'mock-pb-4', code: 'SB-24033', status: 'PAID', title: 'ทัวร์เกาะพีพีเต็มวัน', serviceDate: '2030-02-20', quantity: 2, totalAmount: '2980.00', customerFirstName: 'วิภา', createdAt: '2030-01-13T02:00:00Z'),
    const PartnerBooking(id: 'mock-pb-5', code: 'SB-24034', status: 'PAID', title: 'รถรับส่งสนามบินภูเก็ต', serviceDate: '2030-02-21', quantity: 1, totalAmount: '650.00', customerFirstName: 'ประยุทธ', createdAt: '2030-01-13T03:00:00Z'),
  ];

  PartnerBooking _actionableMock(String partnerId, String bookingId) {
    _partnerScope(partnerId, (m) => m.canManage);
    final b = _mockPartnerBookings.where((x) => x.id == bookingId).firstOrNull;
    if (b == null) throw const ApiError(code: 'NOT_FOUND', message: 'booking not found', status: 404);
    if (b.declined) throw const ApiError(code: 'CONFLICT', message: 'this booking was already declined', status: 409);
    if (b.status != 'PAID') throw const ApiError(code: 'CONFLICT', message: 'only a paid booking can be confirmed', status: 409);
    return b;
  }

  @override
  Future<void> confirmPartnerBooking(String partnerId, String bookingId) async {
    final b = _actionableMock(partnerId, bookingId);
    _mockPartnerBookings[_mockPartnerBookings.indexOf(b)] = b.copyWith(status: 'CONFIRMED');
  }

  @override
  Future<void> declinePartnerBooking(String partnerId, String bookingId, String reason) async {
    final r = reason.trim();
    if (r.length < 5 || r.length > 1000) throw const ApiError(code: 'VALIDATION_ERROR', message: 'reason is required (5-1000 characters)', status: 400);
    final b = _actionableMock(partnerId, bookingId);
    _mockPartnerBookings[_mockPartnerBookings.indexOf(b)] = b.copyWith(declined: true);
  }


  @override
  Future<StaffPage<PartnerSettlement>> partnerSettlements(String partnerId, {int offset = 0, int limit = 20}) async {
    _partnerScope(partnerId, (m) => m.canFinance);
    return _page(const [
      PartnerSettlement(id: 'mock-ps-2', periodFrom: '2029-12-01', periodTo: '2029-12-31', grossSales: '29000.00', commissionTotal: '1450.00', feesTotal: '0.00', refundsTotal: '0.00', netAmount: '27550.00', status: 'UNDER_REVIEW'),
      PartnerSettlement(id: 'mock-ps-1', periodFrom: '2029-11-01', periodTo: '2029-11-30', grossSales: '18000.00', commissionTotal: '900.00', feesTotal: '0.00', refundsTotal: '1000.00', netAmount: '16100.00', status: 'PAID', paidAt: '2029-12-08T03:00:00Z', commissionInvoiceNo: 'CI2029-000001', commissionInvoiceId: 'mock-doc-ps-1'),
    ], offset, limit);
  }

  // availability per product: 14 days from today, same rules as the server (future days only, never below sold)
  final Map<String, List<PartnerAvailabilityDay>> _mockAvailability = {};

  List<PartnerAvailabilityDay> _availabilityOf(String productId) => _mockAvailability.putIfAbsent(productId, () {
        final today = DateTime.now().toUtc();
        String d(int i) => today.add(Duration(days: i)).toIso8601String().substring(0, 10);
        final price = productId == 'mock-sp-2' ? '650.00' : '1490.00';
        return [
          for (var i = 0; i < 14; i++)
            PartnerAvailabilityDay(id: '$productId-d$i', sku: productId == 'mock-sp-2' ? 'CAR' : 'DAY-TOUR', serviceDate: d(i),
                quantityTotal: 20, quantitySold: i % 3 == 0 ? 5 : 1, basePrice: price),
        ];
      });

  final Map<String, PartnerInventoryItem> _mockItems = {
    'mock-sp-1': const PartnerInventoryItem(id: 'mock-sp-1-item', sku: 'DAY-TOUR', status: 'ACTIVE'),
    'mock-sp-2': const PartnerInventoryItem(id: 'mock-sp-2-item', sku: 'CAR', status: 'ACTIVE'),
  };

  void _requireMockProduct(String productId) {
    if (!_mockItems.containsKey(productId)) throw const ApiError(code: 'NOT_FOUND', message: 'product not found', status: 404);
  }

  @override
  Future<PartnerAvailabilityView> partnerAvailability(String partnerId, String productId, {String? from, int days = 30}) async {
    _partnerScope(partnerId, (m) => m.canManage);
    _requireMockProduct(productId);
    if (days < 1 || days > 90) throw const ApiError(code: 'VALIDATION_ERROR', message: 'days must be 1-90', status: 400);
    return PartnerAvailabilityView(days: _availabilityOf(productId).take(days).toList(), items: [_mockItems[productId]!]);
  }

  @override
  Future<(int, int)> openPartnerDays(String partnerId, String productId,
      {required String inventoryItemId, required String from, required String to, required int quantityTotal, required String basePrice}) async {
    _partnerScope(partnerId, (m) => m.canManage);
    _requireMockProduct(productId);
    final item = _mockItems[productId]!;
    if (item.id != inventoryItemId) throw const ApiError(code: 'NOT_FOUND', message: 'inventory item not found', status: 404);
    final f = DateTime.tryParse('${from}T00:00:00Z'), t = DateTime.tryParse('${to}T00:00:00Z');
    final today = DateTime.now().toUtc();
    final todayDate = DateTime.utc(today.year, today.month, today.day);
    String? problem;
    if (f == null || t == null || from.length != 10 || to.length != 10) {
      problem = 'from and to must be YYYY-MM-DD';
    } else if (f.isBefore(todayDate)) {
      problem = 'from cannot be in the past';
    } else if (t.isBefore(f) || t.difference(f).inDays >= 90) {
      problem = 'to must be on or after from, at most 90 days in one request';
    } else if (quantityTotal < 0 || quantityTotal > 100000) {
      problem = 'quantity_total must be 0-100000';
    } else if (!partnerPriceRe.hasMatch(basePrice)) {
      problem = 'base_price is invalid';
    }
    if (problem != null) throw ApiError(code: 'VALIDATION_ERROR', message: problem, status: 400);
    final list = _availabilityOf(productId);
    var created = 0, total = 0;
    for (var d = f!; !d.isAfter(t!); d = d.add(const Duration(days: 1))) {
      total++;
      final iso = d.toIso8601String().substring(0, 10);
      if (list.any((a) => a.serviceDate == iso)) continue;
      list.add(PartnerAvailabilityDay(id: '$productId-$iso', sku: item.sku, serviceDate: iso, quantityTotal: quantityTotal, quantitySold: 0,
          basePrice: double.parse(basePrice).toStringAsFixed(2)));
      created++;
    }
    list.sort((a, b) => a.serviceDate.compareTo(b.serviceDate));
    return (created, total - created);
  }

  @override
  Future<PartnerInventoryItem> setPartnerItemStatus(String partnerId, String itemId, String status) async {
    _partnerScope(partnerId, (m) => m.canManage);
    if (status != 'ACTIVE' && status != 'PAUSED') throw const ApiError(code: 'VALIDATION_ERROR', message: 'status must be ACTIVE or PAUSED', status: 400);
    final key = _mockItems.keys.where((k) => _mockItems[k]!.id == itemId).firstOrNull;
    if (key == null) throw const ApiError(code: 'NOT_FOUND', message: 'inventory item not found', status: 404);
    final it = _mockItems[key]!;
    if (it.retired) throw const ApiError(code: 'CONFLICT', message: 'a retired item cannot be changed', status: 409);
    return _mockItems[key] = PartnerInventoryItem(id: it.id, sku: it.sku, status: status);
  }

  @override
  Future<PartnerAvailabilityDay> updatePartnerAvailability(String partnerId, String availabilityId, {int? quantityTotal, String? basePrice}) async {
    _partnerScope(partnerId, (m) => m.canManage);
    if (quantityTotal == null && basePrice == null) throw const ApiError(code: 'VALIDATION_ERROR', message: 'send quantity_total and/or base_price', status: 400);
    if (quantityTotal != null && (quantityTotal < 0 || quantityTotal > 100000)) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'quantity_total must be 0-100000', status: 400);
    }
    if (basePrice != null && !partnerPriceRe.hasMatch(basePrice)) throw const ApiError(code: 'VALIDATION_ERROR', message: 'base_price is invalid', status: 400);
    for (final list in [_availabilityOf('mock-sp-1'), _availabilityOf('mock-sp-2')]) {
      final i = list.indexWhere((a) => a.id == availabilityId);
      if (i < 0) continue;
      final a = list[i];
      if (!a.editable) throw const ApiError(code: 'CONFLICT', message: 'past days cannot be changed', status: 409);
      if ((quantityTotal ?? a.quantityTotal) < a.quantitySold) {
        throw const ApiError(code: 'CONFLICT', message: 'quantity_total cannot be lower than the quantity already sold', status: 409);
      }
      final p = basePrice == null ? null : double.parse(basePrice).toStringAsFixed(2);
      return list[i] = a.copyWith(quantityTotal: quantityTotal, basePrice: p);
    }
    throw const ApiError(code: 'NOT_FOUND', message: 'availability not found', status: 404);
  }

  // ---- finance queues (same rules as the server: limits by role, never one's own refund, separation of duties) ----

  final List<Map<String, Object?>> _mockRefunds = [
    {'id': 'mock-refund-2', 'booking': 'SB-24017', 'status': 'UNDER_REVIEW', 'amount': '4200.00', 'reason': 'CUSTOMER_CANCEL', 'by': 'somchai@example.com', 'at': '2030-01-11T08:30:00Z'},
    {'id': 'mock-refund-3', 'booking': 'SB-24021', 'status': 'UNDER_REVIEW', 'amount': '12500.00', 'reason': 'SUPPLIER_CANCEL', 'by': 'malee@example.com', 'at': '2030-01-11T10:05:00Z', 'risk': true},
    {'id': 'mock-refund-4', 'booking': 'SB-23988', 'status': 'COMPLETED', 'amount': '800.00', 'reason': 'CUSTOMER_CANCEL', 'by': 'anan@example.com', 'at': '2030-01-08T14:00:00Z'},
  ];

  final List<Map<String, Object?>> _mockSettlements = [
    {'id': 'mock-batch-1', 'partner': 'ตัวอย่างทัวร์แอนด์เทรเวล', 'from': '2029-12-01', 'to': '2029-12-31', 'gross': '29000.00', 'commission': '1450.00', 'refunds': '0.00', 'net': '27550.00', 'status': 'CALCULATED', 'createdBy': 'system', 'reviewedBy': null},
    {'id': 'mock-batch-2', 'partner': 'สมุยไดฟ์ (ข้อมูลทดสอบ)', 'from': '2029-12-01', 'to': '2029-12-31', 'gross': '12000.00', 'commission': '600.00', 'refunds': '1000.00', 'net': '10400.00', 'status': 'UNDER_REVIEW', 'createdBy': 'system', 'reviewedBy': 'other-reviewer@example.com'},
    {'id': 'mock-batch-3', 'partner': 'ตัวอย่างทัวร์แอนด์เทรเวล', 'from': '2029-11-01', 'to': '2029-11-30', 'gross': '18000.00', 'commission': '1800.00', 'refunds': '0.00', 'net': '16200.00', 'status': 'PAID', 'createdBy': 'system', 'reviewedBy': 'other-reviewer@example.com'},
  ];
  int _mockInvoiceNo = 0;

  String? _mockApprovalLimit(AccountInfo a) {
    if (a.roles.contains('CFO_CEO')) return '';
    if (a.roles.contains('FINANCE_MANAGER')) return '50000.00';
    if (a.roles.contains('REFUND_OFFICER')) return '5000.00';
    return null;
  }

  FinanceRefund _toRefund(Map<String, Object?> r, AccountInfo a) {
    final limit = a.canApproveRefunds ? _mockApprovalLimit(a) : null;
    final amount = r['amount']! as String;
    final own = r['by'] == _email;
    final actions = <String>[];
    if (limit != null && !own && (r['status'] == 'UNDER_REVIEW' || r['status'] == 'REQUESTED')) {
      if (limit.isEmpty || double.parse(amount) <= double.parse(limit)) actions.add('approve');
      actions.add('reject');
    }
    return FinanceRefund(
      id: r['id']! as String, bookingId: 'booking-${r['booking']}', bookingCode: r['booking']! as String, status: r['status']! as String,
      method: 'ORIGINAL_METHOD', reasonCode: r['reason']! as String, requestedAmount: amount, calculatedAmount: amount,
      currency: 'THB', riskFlag: r['risk'] == true, requestedByEmail: r['by']! as String, createdAt: r['at']! as String, actions: actions,
    );
  }

  @override
  Future<RefundPage> financeRefunds({String status = '', int offset = 0, int limit = 20}) async {
    _requireSignIn();
    final a = _account();
    if (!a.canViewRefundQueue) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    final all = [for (final r in _mockRefunds) if (status.isEmpty || r['status'] == status) _toRefund(r, a)];
    final page = _page(all, offset, limit);
    return RefundPage(items: page.items, total: page.total, approvalLimit: a.canApproveRefunds ? _mockApprovalLimit(a) : null);
  }

  @override
  Future<String> decideRefund({required String id, required bool approve, String reason = ''}) async {
    _requireSignIn();
    final a = _account();
    if (!a.canApproveRefunds) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    final r = _mockRefunds.where((x) => x['id'] == id).firstOrNull;
    if (r == null) throw const ApiError(code: 'NOT_FOUND', message: 'not found', status: 404);
    final allowed = _toRefund(r, a).actions;
    if (!allowed.contains(approve ? 'approve' : 'reject')) {
      if (r['status'] != 'UNDER_REVIEW') throw const ApiError(code: 'CONFLICT', message: 'refund was already decided', status: 409);
      throw const ApiError(code: 'FORBIDDEN', message: 'above your approval limit or your own refund', status: 403);
    }
    r['status'] = approve ? 'COMPLETED' : 'REJECTED';
    return r['status']! as String;
  }

  FinanceSettlement _toSettlement(Map<String, Object?> s, AccountInfo a) {
    final actions = <String>[];
    final st = s['status'];
    final perms = a.permissions;
    if (st == 'CALCULATED' && perms.contains('settlement.review')) actions.add('review');
    if (st == 'UNDER_REVIEW' && perms.contains('settlement.approve') && s['createdBy'] != _email && s['reviewedBy'] != _email) actions.add('approve');
    if ((st == 'APPROVED' || st == 'FAILED') && perms.contains('settlement.approve')) actions.add('payout');
    if (st == 'PAID' && perms.contains('tax_document.issue') && s['invoiceNo'] == null) actions.add('commission_invoice');
    return FinanceSettlement(
      id: s['id']! as String, partnerId: 'partner-${s['id']}', partnerName: s['partner']! as String, periodFrom: s['from']! as String,
      periodTo: s['to']! as String, currency: 'THB', grossSales: s['gross']! as String, commissionTotal: s['commission']! as String,
      feesTotal: '0.00', refundsTotal: s['refunds']! as String, netAmount: s['net']! as String, status: st! as String,
      createdAt: '2030-01-02T01:00:00Z', actions: actions,
      commissionInvoiceId: s['invoiceNo'] == null ? null : 'mock-doc-${s['id']}', commissionInvoiceNo: s['invoiceNo'] as String?,
    );
  }

  @override
  Future<StaffPage<FinanceSettlement>> financeSettlements({String status = '', int offset = 0, int limit = 20}) async {
    _requireSignIn();
    final a = _account();
    if (!a.canViewSettlements) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    return _page([for (final s in _mockSettlements) if (status.isEmpty || s['status'] == status) _toSettlement(s, a)], offset, limit);
  }

  @override
  Future<void> settlementAction({required String id, required String action}) async {
    _requireSignIn();
    final a = _account();
    final s = _mockSettlements.where((x) => x['id'] == id).firstOrNull;
    if (s == null) throw const ApiError(code: 'NOT_FOUND', message: 'not found', status: 404);
    if (!_toSettlement(s, a).actions.contains(action)) {
      throw const ApiError(code: 'CONFLICT', message: 'not allowed in this state or by the same person', status: 409);
    }
    switch (action) {
      case 'review':
        s['status'] = 'UNDER_REVIEW';
        s['reviewedBy'] = _email;
      case 'approve':
        s['status'] = 'APPROVED';
      case 'payout':
        s['status'] = 'PAID';
      case 'commission_invoice':
        s['invoiceNo'] = 'CI2029-${(++_mockInvoiceNo).toString().padLeft(6, '0')}';
    }
  }

  /// The printable invoice is rendered by the server only; the demo has none to open.
  @override
  Future<Uri> taxDocumentPrintLink(String documentId, {String? partnerId}) async {
    _requireSignIn();
    throw const ApiError(code: 'PRINT_NEEDS_SERVER', message: 'printing needs the real server');
  }

  // ---- Legal entities (design 0006): same rules as the server, in memory ----
  final Map<String, (LegalEntity, String, String)> _legalEntities = {}; // key: 'platform' or partner id -> (entity, tax id, last editor)

  void _requireLegalEntityManager() {
    _requireSignIn();
    if (!_account().canManageLegalEntities) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
  }

  @override
  Future<LegalEntity?> legalEntity({String? partnerId}) async {
    _requireLegalEntityManager();
    return _legalEntities[partnerId ?? 'platform']?.$1;
  }

  @override
  Future<LegalEntity> saveLegalEntity(LegalEntityInput input, {String? partnerId}) async {
    _requireLegalEntityManager();
    if (input.legalName.trim().isEmpty || !isValidThaiTaxId(input.taxId) || !RegExp(r'^[0-9]{5}$').hasMatch(input.branchCode) ||
        input.address.trim().isEmpty || (input.vatRegistered && input.vatEffectiveFrom == null)) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'invalid legal entity', status: 400);
    }
    final key = partnerId ?? 'platform';
    final old = _legalEntities[key];
    final e = LegalEntity(
      id: old?.$1.id ?? 'mock-entity-$key',
      entityType: partnerId == null ? 'PLATFORM' : 'PARTNER',
      legalName: input.legalName.trim(),
      verificationStatus: 'UNVERIFIED',
      taxIdLast4: input.taxId.substring(9),
      branchCode: input.branchCode,
      address: input.address.trim(),
      vatRegistered: input.vatRegistered,
      vatEffectiveFrom: input.vatRegistered ? input.vatEffectiveFrom : null,
    );
    final same = old != null &&
        old.$2 == input.taxId &&
        old.$1.legalName == e.legalName &&
        old.$1.branchCode == e.branchCode &&
        old.$1.address == e.address &&
        old.$1.vatRegistered == e.vatRegistered &&
        old.$1.vatEffectiveFrom == e.vatEffectiveFrom;
    if (same) return old.$1; // nothing changed: the verification stays
    _legalEntities[key] = (e, input.taxId, _email);
    return e;
  }

  @override
  Future<LegalEntity> verifyLegalEntity(String id) async {
    _requireLegalEntityManager();
    final key = _legalEntities.keys.where((k) => _legalEntities[k]!.$1.id == id).firstOrNull;
    if (key == null) throw const ApiError(code: 'NOT_FOUND', message: 'not found', status: 404);
    final (e, tax, editor) = _legalEntities[key]!;
    if (e.verified) throw const ApiError(code: 'CONFLICT', message: 'legal entity is not waiting for verification', status: 409);
    if (editor == _email) {
      throw const ApiError(code: 'FORBIDDEN', message: 'the person who last changed this legal entity cannot verify it', status: 403);
    }
    final v = LegalEntity(
        id: e.id, entityType: e.entityType, legalName: e.legalName, verificationStatus: 'VERIFIED', taxIdLast4: e.taxIdLast4,
        branchCode: e.branchCode, address: e.address, vatRegistered: e.vatRegistered, vatEffectiveFrom: e.vatEffectiveFrom);
    _legalEntities[key] = (v, tax, editor);
    return v;
  }

  /// Same rules as the server: refund.approve only, an APPROVED refund only (409 otherwise). The mock PSP accepts the
  /// new attempt as pending, so the alert clears and the refund is PROCESSING.
  @override
  Future<String> retryRefund(String refundId) async {
    _requireSignIn();
    if (!_account().canApproveRefunds) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    if (refundId != 'mock-refund-1') throw const ApiError(code: 'NOT_FOUND', message: 'not found', status: 404);
    if (_mockRefundRetried) throw const ApiError(code: 'CONFLICT', message: 'refund is not APPROVED', status: 409);
    _mockRefundRetried = true;
    return 'PROCESSING';
  }

  @override
  Future<AdminUsersPage> adminUsers({String query = '', String status = '', int offset = 0, int limit = 20}) async {
    _requireAdmin();
    final q = query.trim().toLowerCase();
    final all = _adminUsers.where((u) => (q.isEmpty || u.email.toLowerCase().contains(q)) && (status.isEmpty || u.status == status)).toList();
    final end = offset + limit > all.length ? all.length : offset + limit;
    return AdminUsersPage(items: offset >= all.length ? const [] : all.sublist(offset, end), total: all.length);
  }

  @override
  Future<AdminUser> adminUser(String id) async {
    _requireAdmin();
    final i = _adminUsers.indexWhere((u) => u.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'user', status: 404);
    return _adminUsers[i];
  }

  @override
  Future<void> setUserStatus({required String id, required String status, String reason = ''}) async {
    _requireAdmin();
    if (status != 'ACTIVE' && status != 'SUSPENDED') throw const ApiError(code: 'VALIDATION_ERROR', message: 'unknown status');
    if (status == 'SUSPENDED' && reason.trim().length < 3) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'a reason is required to suspend an account');
    }
    final i = _adminUsers.indexWhere((u) => u.id == id);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'user', status: 404);
    final user = _adminUsers[i];
    if (user.email == _email) throw const ApiError(code: 'FORBIDDEN', message: 'you cannot change your own account status', status: 403);
    if (user.status == status) return; // same as the server: repeating a status writes and audits nothing
    _adminUsers[i] = user.copyWith(status: status);
    _auditLog.insert(
        0,
        AuditEntry(
            id: 'mock-audit-${_auditLog.length + 1}',
            createdAt: '2030-01-10T00:00:00Z',
            actorEmail: _email,
            action: 'user.status.changed',
            subjectType: 'user',
            subjectId: id,
            before: {'status': user.status},
            after: {'status': status, if (reason.trim().isNotEmpty) 'reason': reason.trim()}));
  }

  // ---- Support tickets (same rules as the backend: own tickets only, max 5 open, closed means closed) ----

  final List<_MockTicket> _tickets = [];

  List<_MockTicket> get _mine => _tickets.where((t) => t.owner == _email).toList();

  _MockTicket _ownTicket(String id) {
    _requireSignIn();
    final i = _tickets.indexWhere((t) => t.id == id && t.owner == _email);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'ticket not found', status: 404); // someone else's looks the same
    return _tickets[i];
  }

  @override
  Future<TicketsPage> myTickets({int offset = 0, int limit = 20}) async {
    _requireSignIn();
    final all = _mine.reversed.map((t) => t.summary).toList(); // newest first
    final end = offset + limit > all.length ? all.length : offset + limit;
    return TicketsPage(items: offset >= all.length ? const [] : all.sublist(offset, end), total: all.length);
  }

  @override
  Future<SupportTicketDetail> myTicket(String id) async => _ownTicket(id).detail;

  @override
  Future<String> createTicket({required String subject, required String category, required String description}) async {
    _requireSignIn();
    final s = subject.trim();
    final d = description.trim();
    if (s.runes.length < 3 || s.runes.length > 120) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'subject must be 3 to 120 characters');
    }
    if (d.isEmpty || d.runes.length > 2000) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'description must be 1 to 2000 characters');
    }
    if (!supportCategoriesTh.containsKey(category)) throw const ApiError(code: 'VALIDATION_ERROR', message: 'unknown category');
    if (_mine.where((t) => t.status == 'OPEN' || t.status == 'IN_PROGRESS').length >= 5) {
      throw const ApiError(code: 'CONFLICT', message: 'too many open tickets', status: 409);
    }
    final t = _MockTicket(id: 'mock-t-${_tickets.length + 1}', owner: _email, subject: s, category: category, description: d);
    _tickets.add(t);
    return t.id;
  }

  @override
  Future<void> replyToMyTicket({required String id, required String body}) async {
    final t = _ownTicket(id);
    final b = body.trim();
    if (b.isEmpty || b.runes.length > 2000) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'body must be 1 to 2000 characters');
    }
    if (t.status == 'CLOSED') throw const ApiError(code: 'CONFLICT', message: 'this ticket is closed', status: 409);
    t.messages.add(SupportMessage(id: '${t.id}-m${t.messages.length + 1}', authorKind: 'CUSTOMER', body: b, createdAt: '2030-01-10T00:00:00Z'));
    if (t.status == 'RESOLVED') t.status = 'IN_PROGRESS'; // same as the server: a reply reopens a resolved ticket
  }

  @override
  Future<void> closeMyTicket(String id) async {
    final t = _ownTicket(id);
    if (t.status == 'CLOSED') throw const ApiError(code: 'CONFLICT', message: 'already closed', status: 409);
    t.status = 'CLOSED';
  }

  final List<FeatureFlag> _flags = [
    const FeatureFlag(key: 'community.posting', enabled: true, description: 'อนุญาตให้ผู้ใช้โพสต์ใหม่ในชุมชน'),
    const FeatureFlag(key: 'coupons.claiming', enabled: true, description: 'อนุญาตให้ผู้ใช้เก็บคูปองด้วยโค้ด'),
  ];

  void _requireConfig() {
    _requireSignIn();
    if (!_account().canManageConfig) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
  }

  @override
  Future<List<FeatureFlag>> featureFlags() async {
    _requireConfig();
    return List.of(_flags);
  }

  @override
  Future<void> setFeatureFlag({required String key, required bool enabled, String reason = ''}) async {
    _requireConfig();
    if (!enabled && reason.trim().isEmpty) {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'reason is required when turning a feature off');
    }
    final i = _flags.indexWhere((f) => f.key == key);
    if (i < 0) throw const ApiError(code: 'NOT_FOUND', message: 'feature flag', status: 404);
    if (_flags[i].enabled == enabled) return; // same as the server: no change, no audit row
    _flags[i] = FeatureFlag(key: key, enabled: enabled, description: _flags[i].description, updatedBy: _email);
    _auditLog.insert(
        0,
        AuditEntry(
            id: 'mock-audit-${_auditLog.length + 1}',
            createdAt: '2030-01-10T00:00:00Z',
            actorEmail: _email,
            action: 'feature_flag.changed',
            subjectType: 'feature_flag',
            subjectId: key,
            before: {'key': key, 'enabled': !enabled},
            after: {'key': key, 'enabled': enabled, if (reason.trim().isNotEmpty) 'reason': reason.trim()}));
  }

  @override
  Future<AuditPage> auditLogs({String action = '', int offset = 0, int limit = 20}) async {
    _requireSignIn();
    if (!_email.startsWith('auditor@')) throw const ApiError(code: 'FORBIDDEN', message: 'forbidden', status: 403);
    final all = _auditLog.where((e) => action.trim().isEmpty || e.action == action.trim()).toList();
    final end = offset + limit > all.length ? all.length : offset + limit;
    return AuditPage(items: offset >= all.length ? const [] : all.sublist(offset, end), total: all.length);
  }

  @override
  Future<List<String>> setTags({required String contentType, required String contentId, required List<String> tags}) async {
    _requireSignIn();
    if (contentType != 'REVIEW' && contentType != 'COMMUNITY_POST') {
      throw const ApiError(code: 'VALIDATION_ERROR', message: 'unsupported content type');
    }
    final reviewIndex = contentType == 'REVIEW' ? _reviews.indexWhere((r) => r.id == contentId) : -1;
    final postIndex = contentType == 'COMMUNITY_POST' ? _posts.indexWhere((p) => p.id == contentId && p.mine) : -1;
    if (reviewIndex < 0 && postIndex < 0) throw const ApiError(code: 'NOT_FOUND', message: 'content', status: 404);
    if (tags.length > 10) throw const ApiError(code: 'VALIDATION_ERROR', message: 'at most 10 tags per item');
    final seen = <String>{};
    final clean = <String>[];
    for (final raw in tags) {
      final label = raw.trim().split(RegExp(r'\s+')).join(' ');
      if (label.isEmpty || label.length > 30) throw const ApiError(code: 'VALIDATION_ERROR', message: 'invalid tag');
      if (seen.add(label.toLowerCase())) clean.add(label);
    }
    if (reviewIndex >= 0) _reviews[reviewIndex] = _reviews[reviewIndex].withTags(clean);
    if (postIndex >= 0) _posts[postIndex] = _posts[postIndex].withTags(clean);
    return clean;
  }
}

class _MockTicket {
  _MockTicket({required this.id, required this.owner, required this.subject, required this.category, required this.description});

  final String id;
  final String owner;
  final String subject;
  final String category;
  final String description;
  String status = 'OPEN';
  String assignedTo = '';
  final List<SupportMessage> messages = [];

  SupportTicket get summary => SupportTicket(
        id: id,
        subject: subject,
        category: category,
        status: status,
        createdAt: '2030-01-10T00:00:00Z',
        updatedAt: '2030-01-10T00:00:00Z',
        replyCount: messages.where((m) => m.fromStaff).length,
      );

  SupportTicketDetail get detail => SupportTicketDetail(ticket: summary, description: description, messages: List.of(messages));
}
