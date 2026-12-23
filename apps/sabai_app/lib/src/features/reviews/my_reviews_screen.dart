import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/util/dates.dart';
import '../../core/widgets/sabai_ui.dart';
import '../../state/reviews_controller.dart';

class MyReviewsScreen extends StatefulWidget {
  const MyReviewsScreen({super.key});

  @override
  State<MyReviewsScreen> createState() => _MyReviewsScreenState();
}

class _MyReviewsScreenState extends State<MyReviewsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ReviewsController>().load();
    });
  }

  Future<void> _delete(String id) async {
    final c = context.read<ReviewsController>();
    final sure = await confirmDialog(context, title: 'ลบรีวิวนี้?', confirmLabel: 'ลบ', confirmKey: const Key('confirmDeleteReview'), destructive: true);
    if (sure) await c.delete(id);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ReviewsController>();
    return Scaffold(
      appBar: AppBar(title: const Text('รีวิวของฉัน')),
      body: c.loading && c.reviews.isEmpty
          ? const LoadingState()
          : c.reviews.isEmpty
              ? (c.error != null
                  ? ErrorState(message: c.error!, onRetry: c.load)
                  : const EmptyState(icon: Icons.star_outline, message: 'ยังไม่มีรีวิว เขียนรีวิวได้จากหน้าการจอง'))
              : ContentWidth(
                child: ListView.builder(
                  padding: const EdgeInsets.all(SabaiSpace.page),
                  itemCount: c.reviews.length,
                  itemBuilder: (context, i) {
                    final r = c.reviews[i];
                    return Card(
                      child: ListTile(
                        key: Key('review-${r.id}'),
                        leading: Icon(Icons.star, color: SabaiStatusColors.of(context).star),
                        title: Text('${r.rating.toStringAsFixed(r.rating == r.rating.roundToDouble() ? 0 : 1)} ดาว'
                            '${r.body.isEmpty ? '' : ' · ${r.body}'}'),
                        subtitle: Text([
                          formatDate(r.date),
                          if (r.tags.isNotEmpty) r.tags.map((t) => '#$t').join(' '),
                        ].join('\n')),
                        isThreeLine: r.tags.isNotEmpty,
                        trailing: IconButton(
                          tooltip: 'ลบรีวิว',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _delete(r.id),
                        ),
                      ),
                    );
                  },
                ),
              ),
    );
  }
}
