class EmploymentPeriod {
  const EmploymentPeriod({
    required this.startDate,
    required this.endDate,
    required this.isCurrent,
  });

  factory EmploymentPeriod.fromJson(dynamic json) {
    final data = json is Map ? json : const {};
    return EmploymentPeriod(
      startDate: data['start_date']?.toString() ?? '',
      endDate: data['end_date']?.toString() ?? '',
      isCurrent:
          data['is_current'] == true || data['is_current']?.toString() == '1',
    );
  }

  final String startDate;
  final String endDate;
  final bool isCurrent;
}
