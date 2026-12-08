import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/calculation_service.dart';

void main() {
  group('HR Zero Wage, Working Hours & Conversion Rate Calculations', () {
    test('computeAutoConversionRate returns 0 when hours or wage is 0 for Daily/Weekly/Monthly', () {
      expect(
        CalculationService.computeAutoConversionRate(
          wageType: 'Daily',
          wageRate: 800,
          dailyWorkingHours: 0,
        ),
        equals(0.0),
      );
      expect(
        CalculationService.computeAutoConversionRate(
          wageType: 'Daily',
          wageRate: 0,
          dailyWorkingHours: 8,
        ),
        equals(0.0),
      );
      expect(
        CalculationService.computeAutoConversionRate(
          wageType: 'Hourly',
          wageRate: 0,
          dailyWorkingHours: 0,
        ),
        equals(0.0),
      );
    });

    test('calculateDailyAttendanceCompensation preserves manual 0 Rs conversion rate and handles 0 working hours', () {
      final resZeroConv = CalculationService.calculateDailyAttendanceCompensation(
        wageType: 'Daily',
        wageRate: 800,
        dailyWorkingHours: 8,
        storedConversionRate: 0.0,
        conversionRateMode: 'manual',
        attDate: DateTime(2026, 12, 8),
        status: 'Present',
        hoursWorked: 8,
        permissionHours: 2,
      );
      expect(resZeroConv['effective_conversion_rate'], equals(0.0));
      expect(resZeroConv['permission_deduction'], equals(0.0));
      expect(resZeroConv['final_payable_salary'], equals(800.0));

      final resZeroHoursAndWage = CalculationService.calculateDailyAttendanceCompensation(
        wageType: 'Daily',
        wageRate: 0,
        dailyWorkingHours: 0,
        storedConversionRate: 0.0,
        conversionRateMode: 'manual',
        attDate: DateTime(2026, 12, 8),
        status: 'Present',
        hoursWorked: 0,
      );
      expect(resZeroHoursAndWage['calculated_daily_salary'], equals(0.0));
      expect(resZeroHoursAndWage['final_payable_salary'], equals(0.0));
    });
  });
}
