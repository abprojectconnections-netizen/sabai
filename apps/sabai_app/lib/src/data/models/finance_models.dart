List<String> _strings(Object? v) => v is List ? v.map((e) => e.toString()).toList() : const [];
String? _opt(Object? v) => v?.toString();

/// A refund in the finance queue. [actions] (approve / reject / execute) is computed by the server for the signed-in
/// person with the rules its endpoints enforce (approval limit, never one's own refund), so the app shows exactly those.
class FinanceRefund {
  const FinanceRefund({
    required this.id,
    required this.bookingId,
    required this.bookingCode,
    required this.status,
    required this.method,
    required this.reasonCode,
    required this.requestedAmount,
    required this.currency,
    required this.createdAt,
    this.pspStatus,
    this.reasonText = '',
    this.calculatedAmount,
    this.approvedAmount,
    this.riskFlag = false,
    this.requestedByEmail = '',
    this.actions = const [],
  });

  final String id;
  final String bookingId;
  final String bookingCode;
  final String status;
  final String? pspStatus;
  final String method;
  final String reasonCode;
  final String reasonText;
  final String requestedAmount;
  final String? calculatedAmount;
  final String? approvedAmount;
  final String currency;
  final bool riskFlag;
  final String requestedByEmail;
  final String createdAt;
  final List<String> actions;

  /// The amount a decision is about: the server's calculation when there is one.
  String get amount => approvedAmount ?? calculatedAmount ?? requestedAmount;

  factory FinanceRefund.fromJson(Map<String, dynamic> j) => FinanceRefund(
        id: (j['id'] ?? '').toString(),
        bookingId: (j['booking_id'] ?? '').toString(),
        bookingCode: (j['booking_code'] ?? '').toString(),
        status: (j['status'] ?? '').toString(),
        pspStatus: _opt(j['psp_refund_status']),
        method: (j['method'] ?? '').toString(),
        reasonCode: (j['reason_code'] ?? '').toString(),
        reasonText: (j['reason_text'] ?? '').toString(),
        requestedAmount: (j['requested_amount'] ?? '').toString(),
        calculatedAmount: _opt(j['calculated_amount']),
        approvedAmount: _opt(j['approved_amount']),
        currency: (j['currency'] ?? 'THB').toString(),
        riskFlag: j['risk_flag'] == true,
        requestedByEmail: (j['requested_by_email'] ?? '').toString(),
        createdAt: (j['created_at'] ?? '').toString(),
        actions: _strings(j['actions']),
      );
}

/// One page of the refund queue. [approvalLimit]: the caller's limit ("" = no upper limit, null = may not approve).
class RefundPage {
  const RefundPage({required this.items, required this.total, this.approvalLimit});

  final List<FinanceRefund> items;
  final int total;
  final String? approvalLimit;
}

/// A partner settlement batch. [actions] (review / approve / payout) respects separation of duties: whoever created or
/// reviewed a batch never gets "approve".
class FinanceSettlement {
  const FinanceSettlement({
    required this.id,
    required this.partnerId,
    required this.partnerName,
    required this.periodFrom,
    required this.periodTo,
    required this.currency,
    required this.grossSales,
    required this.commissionTotal,
    required this.feesTotal,
    required this.refundsTotal,
    required this.netAmount,
    required this.status,
    required this.createdAt,
    this.onHoldReason,
    this.actions = const [],
    this.commissionInvoiceId,
    this.commissionInvoiceNo,
  });

  final String id;
  final String partnerId;
  final String partnerName;
  final String periodFrom;
  final String periodTo;
  final String currency;
  final String grossSales;
  final String commissionTotal;
  final String feesTotal;
  final String refundsTotal;
  final String netAmount;
  final String status;
  final String? onHoldReason;
  final String createdAt;
  final List<String> actions;
  /// Sabai's commission tax invoice for this batch once issued (design 0006); null before.
  final String? commissionInvoiceId;
  final String? commissionInvoiceNo;

  factory FinanceSettlement.fromJson(Map<String, dynamic> j) => FinanceSettlement(
        id: (j['id'] ?? '').toString(),
        partnerId: (j['partner_id'] ?? '').toString(),
        partnerName: (j['partner_name'] ?? '').toString(),
        periodFrom: (j['period_from'] ?? '').toString(),
        periodTo: (j['period_to'] ?? '').toString(),
        currency: (j['currency'] ?? 'THB').toString(),
        grossSales: (j['gross_sales'] ?? '').toString(),
        commissionTotal: (j['commission_total'] ?? '').toString(),
        feesTotal: (j['fees_total'] ?? '').toString(),
        refundsTotal: (j['refunds_total'] ?? '').toString(),
        netAmount: (j['net_amount'] ?? '').toString(),
        status: (j['status'] ?? '').toString(),
        onHoldReason: _opt(j['on_hold_reason']),
        createdAt: (j['created_at'] ?? '').toString(),
        actions: _strings(j['actions']),
        commissionInvoiceId: _opt(j['commission_invoice_id']),
        commissionInvoiceNo: _opt(j['commission_invoice_no']),
      );
}

/// Whether [s] is a 13-digit Thai tax ID with a valid check digit (the server checks the same).
bool isValidThaiTaxId(String s) {
  if (!RegExp(r'^[0-9]{13}$').hasMatch(s)) return false;
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += (s.codeUnitAt(i) - 48) * (13 - i);
  }
  return (11 - sum % 11) % 10 == s.codeUnitAt(12) - 48;
}

/// The tax identity of Sabai (PLATFORM) or of a partner (design 0006). The tax ID is never sent back in full.
class LegalEntity {
  const LegalEntity({
    required this.id,
    required this.entityType,
    required this.legalName,
    required this.verificationStatus,
    this.taxIdLast4,
    this.branchCode,
    this.address,
    this.vatRegistered = false,
    this.vatEffectiveFrom,
  });

  final String id;
  final String entityType;
  final String legalName;
  final String? taxIdLast4;
  final String? branchCode;
  final String? address;
  final bool vatRegistered;
  final String? vatEffectiveFrom;
  final String verificationStatus;

  bool get verified => verificationStatus == 'VERIFIED';

  factory LegalEntity.fromJson(Map<String, dynamic> j) => LegalEntity(
        id: (j['id'] ?? '').toString(),
        entityType: (j['entity_type'] ?? '').toString(),
        legalName: (j['legal_name'] ?? '').toString(),
        verificationStatus: (j['verification_status'] ?? '').toString(),
        taxIdLast4: _opt(j['tax_id_last4']),
        branchCode: _opt(j['branch_code']),
        address: _opt(j['registered_address']),
        vatRegistered: j['vat_registered'] == true,
        vatEffectiveFrom: _opt(j['vat_effective_from']),
      );
}

/// What finance types in to record or change a legal entity (PUT body).
class LegalEntityInput {
  const LegalEntityInput({
    required this.legalName,
    required this.taxId,
    required this.address,
    this.branchCode = '00000',
    this.vatRegistered = false,
    this.vatEffectiveFrom,
  });

  final String legalName;
  final String taxId;
  final String branchCode;
  final String address;
  final bool vatRegistered;
  final String? vatEffectiveFrom;

  Map<String, dynamic> toJson() => {
        'legal_name': legalName,
        'tax_id': taxId,
        'branch_code': branchCode,
        'registered_address': address,
        'vat_registered': vatRegistered,
        if (vatRegistered && vatEffectiveFrom != null) 'vat_effective_from': vatEffectiveFrom,
      };
}
