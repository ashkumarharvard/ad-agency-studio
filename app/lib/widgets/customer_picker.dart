import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';

/// A required customer plus an optional campaign belonging to that customer.
class CustomerCampaignPicker extends StatelessWidget {
  final List<Rec> customers;
  final List<Rec> campaigns;
  final int? customerId;
  final int? campaignId;
  final bool enabled;
  final InputBorder? border;
  final void Function(int? customerId, int? campaignId) onChanged;

  const CustomerCampaignPicker({
    super.key,
    required this.customers,
    required this.campaigns,
    required this.customerId,
    required this.campaignId,
    required this.onChanged,
    this.enabled = true,
    this.border,
  });

  @override
  Widget build(BuildContext context) {
    final own = campaigns.where((c) => c['customer_id'] == customerId);
    // Artists are only offered campaigns a manager has assigned them to.
    final noCampaigns = AppScope.of(context).isManager
        ? 'This customer has no active campaigns. Create one under Campaigns.'
        : 'No active campaigns for this customer are assigned to you. '
              'A manager assigns artists on the Campaigns page.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<int>(
          key: ValueKey('customer-$customerId'),
          initialValue: customerId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Customer',
            border: border,
            helperText: customers.isEmpty
                ? 'A manager must add a customer first.'
                : null,
          ),
          items: [
            for (final c in customers)
              DropdownMenuItem(
                value: c['id'] as int,
                child: Text('${c['name']}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: enabled
              ? (v) => onChanged(
                  v,
                  own.any((c) => c['id'] == campaignId) && v == customerId
                      ? campaignId
                      : null,
                )
              : null,
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<int?>(
          key: ValueKey('campaign-$customerId-$campaignId'),
          initialValue: campaignId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Campaign (optional)',
            border: border,
            helperText: customerId != null && own.isEmpty ? noCampaigns : null,
            helperMaxLines: 3,
          ),
          items: [
            const DropdownMenuItem(value: null, child: Text('No campaign')),
            for (final c in own)
              DropdownMenuItem(
                value: c['id'] as int,
                child: Text('${c['name']}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: enabled && customerId != null
              ? (v) => onChanged(customerId, v)
              : null,
        ),
      ],
    );
  }
}
