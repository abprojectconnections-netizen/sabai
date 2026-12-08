String? _opt(Object? v) => v?.toString();
String _s(Object? v, [String d = '']) => (v ?? d).toString();
int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

/// A partner the signed-in person works for, as GET /partner/me reports it. The server decides what they may see:
/// [canManage] products and bookings (owner, partner admin), [canFinance] settlements (owner, partner finance).
class PartnerMembership {
  const PartnerMembership({
    required this.partnerId,
    required this.legalName,
    required this.status,
    required this.memberRole,
    required this.canManage,
    required this.canFinance,
    this.bookingsToConfirm = 0,
  });

  final String partnerId;
  final String legalName;
  final String status;
  final String memberRole;
  final bool canManage;
  final bool canFinance;

  /// Paid bookings still waiting for this partner to confirm or decline (0 for people who cannot act on them).
  final int bookingsToConfirm;

  PartnerMembership withToConfirm(int n) => PartnerMembership(
      partnerId: partnerId, legalName: legalName, status: status, memberRole: memberRole, canManage: canManage, canFinance: canFinance,
      bookingsToConfirm: n < 0 ? 0 : n);

  String get roleTh => switch (memberRole) {
        'OWNER' => 'เจ้าของ',
        'PARTNER_ADMIN' => 'ผู้ดูแลร้าน',
        'PARTNER_FINANCE' => 'การเงินของร้าน',
        _ => memberRole,
      };

  factory PartnerMembership.fromJson(Map<String, dynamic> j) => PartnerMembership(
        partnerId: _s(j['partner_id']),
        legalName: _s(j['legal_name']),
        status: _s(j['status']),
        memberRole: _s(j['member_role']),
        canManage: j['can_manage'] == true,
        canFinance: j['can_finance'] == true,
        bookingsToConfirm: _i(j['bookings_to_confirm']),
      );
}

class PartnerProduct {
  const PartnerProduct({
    required this.id,
    required this.title,
    required this.category,
    required this.confirmationMode,
    this.priceFrom,
    this.next30Remaining = 0,
    this.next30Sold = 0,
  });

  final String id;
  final String title;
  final String category;
  final String confirmationMode;
  final String? priceFrom;
  final int next30Remaining;
  final int next30Sold;

  factory PartnerProduct.fromJson(Map<String, dynamic> j) => PartnerProduct(
        id: _s(j['id']),
        title: _s(j['title']),
        category: _s(j['category']),
        confirmationMode: _s(j['confirmation_mode']),
        priceFrom: _opt(j['price_from']),
        next30Remaining: _i(j['next_30_days_remaining']),
        next30Sold: _i(j['next_30_days_sold']),
      );
}

/// A booking of the partner's product. Customer data is the first name only (the server sends nothing more).
class PartnerBooking {
  const PartnerBooking({
    required this.id,
    required this.code,
    required this.status,
    required this.title,
    required this.quantity,
    required this.totalAmount,
    required this.customerFirstName,
    required this.createdAt,
    this.serviceDate,
    this.declined = false,
  });

  final String id;
  final String code;
  final String status;
  final String title;
  final String? serviceDate;
  final int quantity;
  final String totalAmount;
  final String customerFirstName;
  final String createdAt;

  /// The partner said it cannot serve this booking; the Sabai team is handling it (no money moved by the partner).
  final bool declined;

  /// What the partner can still do: confirm or decline a paid booking that has not been declined.
  bool get actionable => status == 'PAID' && !declined;

  PartnerBooking copyWith({String? status, bool? declined}) => PartnerBooking(
        id: id,
        code: code,
        status: status ?? this.status,
        title: title,
        serviceDate: serviceDate,
        quantity: quantity,
        totalAmount: totalAmount,
        customerFirstName: customerFirstName,
        createdAt: createdAt,
        declined: declined ?? this.declined,
      );

  factory PartnerBooking.fromJson(Map<String, dynamic> j) => PartnerBooking(
        id: _s(j['id']),
        code: _s(j['booking_code']),
        status: _s(j['status']),
        title: _s(j['title']),
        serviceDate: _opt(j['service_date']),
        quantity: _i(j['quantity']),
        totalAmount: _s(j['total_amount'], '0'),
        customerFirstName: _s(j['customer_first_name']),
        createdAt: _s(j['created_at']),
        declined: j['declined'] == true,
      );
}

class PartnerSettlement {
  const PartnerSettlement({
    required this.id,
    required this.periodFrom,
    required this.periodTo,
    required this.grossSales,
    required this.commissionTotal,
    required this.feesTotal,
    required this.refundsTotal,
    required this.netAmount,
    required this.status,
    this.onHoldReason,
    this.paidAt,
    this.commissionInvoiceNo,
    this.commissionInvoiceId,
  });

  final String id;
  final String periodFrom;
  final String periodTo;
  final String grossSales;
  final String commissionTotal;
  final String feesTotal;
  final String refundsTotal;
  final String netAmount;
  final String status;
  final String? onHoldReason;
  final String? paidAt;
  /// Number of Sabai's commission tax invoice for this batch (design 0006), once issued.
  final String? commissionInvoiceNo;
  final String? commissionInvoiceId;

  factory PartnerSettlement.fromJson(Map<String, dynamic> j) => PartnerSettlement(
        id: _s(j['id']),
        periodFrom: _s(j['period_from']),
        periodTo: _s(j['period_to']),
        grossSales: _s(j['gross_sales'], '0'),
        commissionTotal: _s(j['commission_total'], '0'),
        feesTotal: _s(j['fees_total'], '0'),
        refundsTotal: _s(j['refunds_total'], '0'),
        netAmount: _s(j['net_amount'], '0'),
        status: _s(j['status']),
        onHoldReason: _opt(j['on_hold_reason']),
        paidAt: _opt(j['paid_at']),
        commissionInvoiceNo: _opt(j['commission_invoice_no']),
        commissionInvoiceId: _opt(j['commission_invoice_id']),
      );
}

/// One day of capacity and price for a partner's product (GET /partner/{pid}/products/{prod}/availability).
/// [editable] is false for past days; the server refuses changes to them and capacity below [quantitySold].
class PartnerAvailabilityDay {
  const PartnerAvailabilityDay({
    required this.id,
    required this.sku,
    required this.serviceDate,
    required this.quantityTotal,
    required this.quantitySold,
    required this.basePrice,
    this.currency = 'THB',
    this.editable = true,
  });

  final String id;
  final String sku;
  final String serviceDate;
  final int quantityTotal;
  final int quantitySold;
  final String basePrice;
  final String currency;
  final bool editable;

  int get remaining => quantityTotal - quantitySold;

  PartnerAvailabilityDay copyWith({int? quantityTotal, String? basePrice}) => PartnerAvailabilityDay(
        id: id,
        sku: sku,
        serviceDate: serviceDate,
        quantityTotal: quantityTotal ?? this.quantityTotal,
        quantitySold: quantitySold,
        basePrice: basePrice ?? this.basePrice,
        currency: currency,
        editable: editable,
      );

  factory PartnerAvailabilityDay.fromJson(Map<String, dynamic> j) => PartnerAvailabilityDay(
        id: _s(j['id']),
        sku: _s(j['sku']),
        serviceDate: _s(j['service_date']),
        quantityTotal: _i(j['quantity_total']),
        quantitySold: _i(j['quantity_sold']),
        basePrice: _s(j['base_price'], '0'),
        currency: _s(j['currency'], 'THB'),
        editable: j['editable'] != false,
      );
}

/// The same rule the server applies to base_price: a non-negative amount with at most 2 decimals.
final partnerPriceRe = RegExp(r'^[0-9]{1,8}(\.[0-9]{1,2})?$');

/// An item of a partner's product (a sellable unit with its own days). ACTIVE sells; PAUSED is hidden from the
/// catalogue and refuses new bookings; RETIRED is final and only the platform sets it.
class PartnerInventoryItem {
  const PartnerInventoryItem({required this.id, required this.sku, required this.status});

  final String id;
  final String sku;
  final String status;

  bool get active => status == 'ACTIVE';
  bool get retired => status == 'RETIRED';

  factory PartnerInventoryItem.fromJson(Map<String, dynamic> j) =>
      PartnerInventoryItem(id: _s(j['id']), sku: _s(j['sku']), status: _s(j['status']));
}

/// GET /partner/{pid}/products/{prod}/availability: the days and the product's items.
class PartnerAvailabilityView {
  const PartnerAvailabilityView({required this.days, required this.items});

  final List<PartnerAvailabilityDay> days;
  final List<PartnerInventoryItem> items;
}
