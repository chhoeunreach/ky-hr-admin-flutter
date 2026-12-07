import '../employmentperiod.dart';
import 'package:cnattendance/data/source/network/model/employeedetailresponse/AllAward.dart';

class Data {
  String address;
  String avatar;
  String branch;
  String department;
  String dob;
  String employment_type;
  String gender;
  String joining_date;
  String name;
  String phone;
  String post;
  String user_type;
  String username;
  List<AllAward> all_awards;
  String first_joining_date;
  String current_joining_date;
  List<EmploymentPeriod> employment_periods;
  String total_employed_days;
  bool employment_history_may_be_incomplete;

  Data(
      {required this.address,
      required this.avatar,
      required this.branch,
      required this.department,
      required this.dob,
      required this.employment_type,
      required this.gender,
      required this.joining_date,
      required this.name,
      required this.phone,
      required this.post,
      required this.user_type,
      required this.username,
      required this.all_awards,
      this.first_joining_date = '',
      this.current_joining_date = '',
      this.employment_periods = const [],
      this.total_employed_days = '',
      this.employment_history_may_be_incomplete = false});

  factory Data.fromJson(Map<String, dynamic> json) {
    return Data(
      address: json['address']?.toString() ?? '',
      avatar: json['avatar']?.toString() ?? '',
      branch: json['branch']?.toString() ?? '',
      department: json['department']?.toString() ?? '',
      dob: json['dob']?.toString() ?? '',
      employment_type: json['employment_type']?.toString() ?? '',
      gender: json['gender']?.toString() ?? '',
      joining_date: json['joining_date']?.toString() ?? '',
      first_joining_date: json['first_joining_date']?.toString() ??
          json['joining_date']?.toString() ??
          '',
      current_joining_date: json.containsKey('current_joining_date')
          ? json['current_joining_date']?.toString() ?? ''
          : json['joining_date']?.toString() ?? '',
      employment_periods: (json['employment_periods'] as List? ?? const [])
          .map(EmploymentPeriod.fromJson)
          .toList(),
      total_employed_days: json['total_employed_days']?.toString() ?? '',
      employment_history_may_be_incomplete:
          json['employment_history_may_be_incomplete'] == true,
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      post: json['post']?.toString() ?? '',
      user_type: json['user_type']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      all_awards: (json['awards'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AllAward.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = new Map<String, dynamic>();
    data['address'] = this.address;
    data['avatar'] = this.avatar;
    data['branch'] = this.branch;
    data['department'] = this.department;
    data['dob'] = this.dob;
    data['employment_type'] = this.employment_type;
    data['gender'] = this.gender;
    data['joining_date'] = this.joining_date;
    data['first_joining_date'] = this.first_joining_date;
    data['current_joining_date'] = this.current_joining_date;
    data['total_employed_days'] = this.total_employed_days;
    data['employment_history_may_be_incomplete'] =
        this.employment_history_may_be_incomplete;
    data['employment_periods'] = this
        .employment_periods
        .map((period) => {
              'start_date': period.startDate,
              'end_date': period.endDate,
              'is_current': period.isCurrent,
            })
        .toList();
    data['name'] = this.name;
    data['phone'] = this.phone;
    data['post'] = this.post;
    data['user_type'] = this.user_type;
    data['username'] = this.username;
    return data;
  }
}
