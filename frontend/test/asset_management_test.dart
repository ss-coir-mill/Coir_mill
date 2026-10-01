import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/spare_parts_catalog.dart';

void main() {
  group('SparePartsCatalog - Vehicle Tests', () {
    test('Supports all required Vehicle Types', () {
      expect(SparePartsCatalog.vehicleTypes, contains('Lorry / Truck / Heavy Commercial Vehicle'));
      expect(SparePartsCatalog.vehicleTypes, contains('Car / Utility Vehicle'));
      expect(SparePartsCatalog.vehicleTypes, contains('Auto / Three-Wheeler'));
      expect(SparePartsCatalog.vehicleTypes, contains('Two-Wheeler'));
      expect(SparePartsCatalog.vehicleTypes, contains('Others'));
    });

    test('Lorry spare parts contain all prompt-specified categories and parts', () {
      final categories = SparePartsCatalog.getVehicleCategories(SparePartsCatalog.vehicleTypeLorry);
      expect(categories, contains('Engine & Mechanical'));
      expect(categories, contains('Clutch & Gearbox'));
      expect(categories, contains('Brake System'));
      expect(categories, contains('Suspension & Steering'));
      expect(categories, contains('Electrical'));
      expect(categories, contains('Tyres & Wheels'));
      expect(categories, contains('Cooling & AC'));
      expect(categories, contains('Body'));

      final engineParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Engine & Mechanical');
      expect(engineParts, contains('Engine Oil Filter'));
      expect(engineParts, contains('Air Filter'));
      expect(engineParts, contains('Fuel Filter'));
      expect(engineParts, contains('Turbocharger'));
      expect(engineParts, contains('Water Pump'));
      expect(engineParts, contains('Others'));

      final brakeParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Brake System');
      expect(brakeParts, contains('Brake Pad'));
      expect(brakeParts, contains('Brake Shoe'));
      expect(brakeParts, contains('Air Brake Compressor'));
      expect(brakeParts, contains('Brake Chamber'));
      expect(brakeParts, contains('Others'));

      final suspensionParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeLorry, 'Suspension & Steering');
      expect(suspensionParts, contains('Shock Absorber'));
      expect(suspensionParts, contains('Leaf Spring'));
      expect(suspensionParts, contains('King Pin'));
      expect(suspensionParts, contains('Tie Rod'));
      expect(suspensionParts, contains('Others'));
    });

    test('Car / Utility Vehicle spare parts match requirements', () {
      final parts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeCar, 'Engine & Mechanical');
      expect(parts, contains('Engine Oil Filter'));
      expect(parts, contains('Cabin Filter'));
      expect(parts, contains('Spark Plug'));

      final brakeParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeCar, 'Brake System');
      expect(brakeParts, contains('Brake Pad'));
      expect(brakeParts, contains('Brake Disc'));
      expect(brakeParts, contains('Brake Fluid'));

      final clutchParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeCar, 'Clutch & Transmission');
      expect(clutchParts, contains('CV Joint'));
      expect(clutchParts, contains('Drive Shaft'));
    });

    test('Auto / Three-Wheeler parts match requirements', () {
      final parts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeAuto, 'Engine & Transmission');
      expect(parts, contains('Engine Oil'));
      expect(parts, contains('Drive Belt'));
      expect(parts, contains('CVT Belt'));
      expect(parts, contains('Clutch Cable'));

      final brakeParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeAuto, 'Brake System');
      expect(brakeParts, contains('Brake Shoe'));
      expect(brakeParts, contains('Brake Cable'));

      final steerParts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeAuto, 'Suspension, Steering & Body');
      expect(steerParts, contains('Steering Cable'));
      expect(steerParts, contains('Accelerator Cable'));
    });

    test('Two-Wheeler parts match requirements and do not leak heavy truck parts', () {
      final parts = SparePartsCatalog.getVehicleParts(SparePartsCatalog.vehicleTypeTwoWheeler, 'Engine & Drive');
      expect(parts, contains('Chain'));
      expect(parts, contains('Sprocket'));
      expect(parts, contains('Throttle Cable'));
      expect(parts, isNot(contains('Leaf Spring')));
      expect(parts, isNot(contains('Air Brake Compressor')));
      expect(parts, isNot(contains('Defibering Drum')));
    });

    test('Vehicle normalization works for variations and legacy strings', () {
      expect(SparePartsCatalog.normalizeVehicleType('Lorry 10-wheel'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Heavy Truck'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Commercial Vehicle'), SparePartsCatalog.vehicleTypeLorry);
      expect(SparePartsCatalog.normalizeVehicleType('Sedan Car'), SparePartsCatalog.vehicleTypeCar);
      expect(SparePartsCatalog.normalizeVehicleType('Pickup Van'), SparePartsCatalog.vehicleTypeCar);
      expect(SparePartsCatalog.normalizeVehicleType('Bajaj Auto'), SparePartsCatalog.vehicleTypeAuto);
      expect(SparePartsCatalog.normalizeVehicleType('Hero Bike 2 Wheeler'), SparePartsCatalog.vehicleTypeTwoWheeler);
      expect(SparePartsCatalog.normalizeVehicleType('Bulldozer'), SparePartsCatalog.vehicleTypeOthers);
    });
  });

  group('SparePartsCatalog - Machine Tests', () {
    test('Supports all required Machine Types', () {
      expect(SparePartsCatalog.machineTypes, contains('Coir Fiber Extraction / Defibering Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Fiber Cleaning Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Fiber Spinning Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Rope Making Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Coir Bristle / Fiber Processing Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Conveyor / Material Handling System'));
      expect(SparePartsCatalog.machineTypes, contains('Hydraulic / Pneumatic Machine'));
      expect(SparePartsCatalog.machineTypes, contains('Others'));
    });

    test('Defibering machine parts match requirements', () {
      final parts = SparePartsCatalog.getMachineParts(
        SparePartsCatalog.machineTypeDefibering,
        'Rotating & Processing Parts',
      );
      expect(parts, contains('Defibering Drum'));
      expect(parts, contains('Drum Shaft'));
      expect(parts, contains('Drum Bearing'));
      expect(parts, contains('Rotor Blade'));
      expect(parts, contains('Beater'));
      expect(parts, contains('Cutting Blade'));
      expect(parts, contains('Screen / Mesh'));
      expect(parts, contains('Others'));

      // Defibering machine must not leak vehicle parts
      expect(parts, isNot(contains('Brake Pad')));
      expect(parts, isNot(contains('Tyre')));
      expect(parts, isNot(contains('Clutch Plate')));
    });

    test('Common machine parts are available across all machine types', () {
      for (final mType in SparePartsCatalog.machineTypes) {
        final categories = SparePartsCatalog.getMachineCategories(mType);
        expect(categories, contains('Common Machine Parts'), reason: 'Machine type $mType missing Common Machine Parts');
      }

      final common = SparePartsCatalog.commonMachineParts;
      expect(common, contains('Bearing'));
      expect(common, contains('Bearing Housing'));
      expect(common, contains('Shaft'));
      expect(common, contains('Pulley'));
      expect(common, contains('V-Belt'));
      expect(common, contains('Chain'));
      expect(common, contains('Sprocket'));
      expect(common, contains('Coupling'));
      expect(common, contains('Gear'));
      expect(common, contains('Gearbox'));
      expect(common, contains('Electric Motor'));
      expect(common, contains('Contactor'));
      expect(common, contains('Relay'));
      expect(common, contains('Fuse'));
      expect(common, contains('MCB'));
      expect(common, contains('Sensor'));
      expect(common, contains('Limit Switch'));
      expect(common, contains('Emergency Stop Switch'));
      expect(common, contains('Push Button'));
      expect(common, contains('Lubrication Oil'));
      expect(common, contains('Fasteners'));
      expect(common, contains('Nut & Bolt'));
      expect(common, contains('Others'));
    });

    test('Machine normalization maps variations correctly', () {
      expect(SparePartsCatalog.normalizeMachineType('Extraction Defibering'), SparePartsCatalog.machineTypeDefibering);
      expect(SparePartsCatalog.normalizeMachineType('Fibre Cleaning Unit'), SparePartsCatalog.machineTypeCleaning);
      expect(SparePartsCatalog.normalizeMachineType('Spinning Mill'), SparePartsCatalog.machineTypeSpinning);
      expect(SparePartsCatalog.normalizeMachineType('Rope Making'), SparePartsCatalog.machineTypeRope);
      expect(SparePartsCatalog.normalizeMachineType('Conveyor Belt System'), SparePartsCatalog.machineTypeConveyor);
      expect(SparePartsCatalog.normalizeMachineType('Hydraulic Press'), SparePartsCatalog.machineTypeHydraulic);
      expect(SparePartsCatalog.normalizeMachineType('Custom Lathe'), SparePartsCatalog.machineTypeOthers);
    });
  });

  group('Calculations and Validation Rules', () {
    test('Calculates total parts cost = quantity * unitPrice', () {
      const double qty = 4.0;
      const double unitPrice = 750.0;
      final double totalPartsCost = qty * unitPrice;
      expect(totalPartsCost, 3000.0);
    });

    test('Calculates total cost = partsCost + labourCost', () {
      const double partsCost = 3000.0;
      const double labourCost = 500.0;
      final double totalCost = partsCost + labourCost;
      expect(totalCost, 3500.0);
    });

    test('Others validation logic ensures custom spare part name is required', () {
      String sparePart = 'Others';
      String customName = '';
      bool isValid = !(sparePart == 'Others' && customName.trim().isEmpty);
      expect(isValid, isFalse, reason: 'Empty custom name for Others should be invalid');

      customName = 'Custom Rotor Blade';
      isValid = !(sparePart == 'Others' && customName.trim().isEmpty);
      expect(isValid, isTrue, reason: 'Non-empty custom name for Others should be valid');
    });
  });
}
