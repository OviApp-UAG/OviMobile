import 'package:material_ui/material_ui.dart';

import '../../api/api_result.dart';
import '../../api/user_messages.dart';
import 'indicator_models.dart';

abstract interface class IndicatorService {
  Future<IndicatorListResult> loadIndicators({required String ranchId});
}

sealed class IndicatorListResult {
  const IndicatorListResult();
}

final class IndicatorListLoaded extends IndicatorListResult {
  const IndicatorListLoaded(this.indicators);
  final List<RanchIndicator> indicators;
}

final class IndicatorListFailed extends IndicatorListResult {
  const IndicatorListFailed({required this.message, this.supportReference});
  final UserMessage message;
  final String? supportReference;
}

final class IndicatorServiceScope extends InheritedWidget {
  const IndicatorServiceScope({
    super.key,
    required this.service,
    required super.child,
  });

  final IndicatorService? service;

  static IndicatorService? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<IndicatorServiceScope>()
      ?.service;

  @override
  bool updateShouldNotify(IndicatorServiceScope oldWidget) =>
      !identical(service, oldWidget.service);
}

IndicatorListResult indicatorFailure(ApiResult result) => IndicatorListFailed(
  message: describeApiFailure(result as ApiFailure),
  supportReference: result.requestId,
);
