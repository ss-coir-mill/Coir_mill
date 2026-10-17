/// Catalog and master data for Vehicle & FactoryAsset Spare Parts.
/// Implements type-dependent spare part categories and items.
class SparePartsCatalog {
  // ===========================================================================
  // 1. VEHICLE CATALOG
  // ===========================================================================

  static const String vehicleTypeLorry =
      'Lorry / Truck / Heavy Commercial Vehicle';
  static const String vehicleTypeCar = 'Car / Utility Vehicle';
  static const String vehicleTypeAuto = 'Auto / Three-Wheeler';
  static const String vehicleTypeTwoWheeler = 'Two-Wheeler';
  static const String vehicleTypeOthers = 'Others';

  static const List<String> vehicleTypes = [
    vehicleTypeLorry,
    vehicleTypeCar,
    vehicleTypeAuto,
    vehicleTypeTwoWheeler,
    vehicleTypeOthers,
  ];

  /// Normalizes any free-form or legacy vehicle type string to standard catalog type
  static String normalizeVehicleType(String? raw) {
    if (raw == null || raw.trim().isEmpty) return vehicleTypeLorry;
    final l = raw.trim().toLowerCase();
    if (l.contains('lorry') ||
        l.contains('truck') ||
        l.contains('tractor') ||
        l.contains('heavy') ||
        l.contains('commercial')) {
      return vehicleTypeLorry;
    }
    if (l.contains('car') ||
        l.contains('utility') ||
        l.contains('van') ||
        l.contains('pickup')) {
      return vehicleTypeCar;
    }
    if (l.contains('auto') || l.contains('three') || l.contains('3')) {
      return vehicleTypeAuto;
    }
    if (l.contains('two') ||
        l.contains('bike') ||
        l.contains('scooter') ||
        l.contains('motorcycle') ||
        l.contains('2')) {
      return vehicleTypeTwoWheeler;
    }
    return vehicleTypeOthers;
  }

  // --- Lorry / Truck / Heavy Commercial Vehicle Parts ---
  static const Map<String, List<String>> lorrySpareParts = {
    'Engine & Mechanical': [
      'Engine Oil Filter',
      'Air Filter',
      'Fuel Filter',
      'Oil Filter',
      'V-Belt / Serpentine Belt',
      'Timing Belt / Timing Chain',
      'Radiator',
      'Radiator Hose',
      'Water Pump',
      'Thermostat',
      'Engine Mount',
      'Gasket Set',
      'Head Gasket',
      'Turbocharger',
      'Turbo Hose',
      'Injector',
      'Fuel Pump',
      'Alternator',
      'Starter Motor',
      'Glow Plug',
      'Others',
    ],
    'Clutch & Gearbox': [
      'Clutch Plate',
      'Pressure Plate',
      'Clutch Bearing',
      'Clutch Master Cylinder',
      'Clutch Slave Cylinder',
      'Gearbox Oil',
      'Gearbox Mount',
      'Gear Lever Components',
      'Others',
    ],
    'Brake System': [
      'Brake Pad',
      'Brake Shoe',
      'Brake Disc',
      'Brake Drum',
      'Brake Lining',
      'Brake Master Cylinder',
      'Brake Wheel Cylinder',
      'Brake Caliper',
      'Brake Hose',
      'Air Brake Compressor',
      'Air Brake Valve',
      'Brake Chamber',
      'Others',
    ],
    'Suspension & Steering': [
      'Shock Absorber',
      'Leaf Spring',
      'Coil Spring',
      'Suspension Bush',
      'U-Bolt',
      'King Pin',
      'Tie Rod',
      'Tie Rod End',
      'Ball Joint',
      'Steering Rod',
      'Steering Box',
      'Wheel Bearing',
      'Others',
    ],
    'Electrical': [
      'Battery',
      'Alternator',
      'Starter Motor',
      'Fuse',
      'Relay',
      'Headlight',
      'Tail Light',
      'Indicator',
      'Wiring',
      'Horn',
      'Wiper Motor',
      'Wiper Blade',
      'Sensors',
      'Others',
    ],
    'Tyres & Wheels': [
      'Front Tyre',
      'Rear Tyre',
      'Spare Tyre',
      'Wheel Rim',
      'Wheel Nut',
      'Wheel Stud',
      'Valve',
      'Others',
    ],
    'Cooling & AC': [
      'Radiator',
      'Radiator Fan',
      'Fan Belt',
      'Water Pump',
      'Coolant Hose',
      'AC Compressor',
      'AC Condenser',
      'AC Filter',
      'Blower Motor',
      'Others',
    ],
    'Body': [
      'Headlight',
      'Mirror',
      'Door Handle',
      'Door Lock',
      'Mud Flap',
      'Bumper',
      'Windshield',
      'Wiper',
      'Cabin Mount',
      'Others',
    ],
  };

  // --- Car / Utility Vehicle Parts ---
  static const Map<String, List<String>> carSpareParts = {
    'Engine & Mechanical': [
      'Engine Oil Filter',
      'Air Filter',
      'Fuel Filter',
      'Cabin Filter',
      'Spark Plug',
      'Ignition Coil',
      'Radiator',
      'Water Pump',
      'Thermostat',
      'Fan Belt',
      'AC Compressor',
      'AC Filter',
      'Others',
    ],
    'Brake System': [
      'Brake Pad',
      'Brake Disc',
      'Brake Shoe',
      'Brake Drum',
      'Brake Fluid',
      'Others',
    ],
    'Clutch & Transmission': [
      'Clutch Plate',
      'Clutch Bearing',
      'CV Joint',
      'Drive Shaft',
      'Others',
    ],
    'Suspension & Steering': [
      'Shock Absorber',
      'Suspension Bush',
      'Tie Rod End',
      'Ball Joint',
      'Wheel Bearing',
      'Others',
    ],
    'Electrical & Body': [
      'Battery',
      'Alternator',
      'Starter Motor',
      'Wiper Blade',
      'Headlight',
      'Tail Light',
      'Tyres',
      'Wheel Rim',
      'Others',
    ],
    'General / Others': ['Others'],
  };

  // --- Auto / Three-Wheeler Parts ---
  static const Map<String, List<String>> autoSpareParts = {
    'Engine & Transmission': [
      'Engine Oil',
      'Oil Filter',
      'Air Filter',
      'Fuel Filter',
      'Spark Plug',
      'Clutch Plate',
      'Clutch Cable',
      'Drive Belt',
      'CVT Belt',
      'Others',
    ],
    'Brake System': [
      'Brake Shoe',
      'Brake Cable',
      'Brake Pad',
      'Brake Drum',
      'Others',
    ],
    'Electrical': [
      'Battery',
      'Starter Motor',
      'Alternator',
      'Headlight',
      'Tail Light',
      'Indicator',
      'Horn',
      'Others',
    ],
    'Suspension, Steering & Body': [
      'Shock Absorber',
      'Wheel Bearing',
      'Steering Cable',
      'Accelerator Cable',
      'Tyre',
      'Tube',
      'Wheel Rim',
      'Mirror',
      'Others',
    ],
    'General / Others': ['Others'],
  };

  // --- Two-Wheeler Parts ---
  static const Map<String, List<String>> twoWheelerSpareParts = {
    'Engine & Drive': [
      'Engine Oil',
      'Oil Filter',
      'Air Filter',
      'Spark Plug',
      'Clutch Plate',
      'Clutch Cable',
      'Chain',
      'Sprocket',
      'Throttle Cable',
      'Accelerator Cable',
      'Others',
    ],
    'Brake System': [
      'Brake Pad',
      'Brake Shoe',
      'Brake Disc',
      'Brake Cable',
      'Others',
    ],
    'Electrical': [
      'Battery',
      'Starter Motor',
      'Alternator',
      'Headlight',
      'Tail Light',
      'Indicator',
      'Horn',
      'Others',
    ],
    'Suspension & Wheels': [
      'Shock Absorber',
      'Wheel Bearing',
      'Tyre',
      'Tube',
      'Wheel Rim',
      'Others',
    ],
    'General / Others': ['Others'],
  };

  // --- Vehicle Others Parts ---
  static const Map<String, List<String>> otherVehicleSpareParts = {
    'Engine & Mechanical': [
      'Oil Filter',
      'Air Filter',
      'Fuel Filter',
      'Belts',
      'Radiator',
      'Others',
    ],
    'Brake System': ['Brake Pad', 'Brake Shoe', 'Brake Disc', 'Others'],
    'Electrical': [
      'Battery',
      'Alternator',
      'Starter Motor',
      'Lights',
      'Others',
    ],
    'Tyres & Wheels': ['Tyres', 'Tubes', 'Wheel Rim', 'Others'],
    'General / Others': ['Others'],
  };

  /// Returns categories for a vehicle type
  static List<String> getVehicleCategories(String? vehicleType) {
    final norm = normalizeVehicleType(vehicleType);
    switch (norm) {
      case vehicleTypeLorry:
        return lorrySpareParts.keys.toList();
      case vehicleTypeCar:
        return carSpareParts.keys.toList();
      case vehicleTypeAuto:
        return autoSpareParts.keys.toList();
      case vehicleTypeTwoWheeler:
        return twoWheelerSpareParts.keys.toList();
      default:
        return otherVehicleSpareParts.keys.toList();
    }
  }

  /// Returns spare parts for a vehicle type and category
  static List<String> getVehicleParts(String? vehicleType, String? category) {
    if (category == null || category.isEmpty) return ['Others'];
    final norm = normalizeVehicleType(vehicleType);
    Map<String, List<String>> map;
    switch (norm) {
      case vehicleTypeLorry:
        map = lorrySpareParts;
        break;
      case vehicleTypeCar:
        map = carSpareParts;
        break;
      case vehicleTypeAuto:
        map = autoSpareParts;
        break;
      case vehicleTypeTwoWheeler:
        map = twoWheelerSpareParts;
        break;
      default:
        map = otherVehicleSpareParts;
    }

    final list = map[category];
    if (list != null && list.isNotEmpty) {
      if (!list.contains('Others')) {
        return [...list, 'Others'];
      }
      return list;
    }
    return ['Others'];
  }

  // ===========================================================================
  // 2. MACHINE CATALOG
  // ===========================================================================

  static const String machineTypeDefibering =
      'Coir Fiber Extraction / Defibering Machine';
  static const String machineTypeCleaning = 'Coir Fiber Cleaning Machine';
  static const String machineTypeSpinning = 'Coir Fiber Spinning Machine';
  static const String machineTypeRope = 'Coir Rope Making Machine';
  static const String machineTypeBristle =
      'Coir Bristle / Fiber Processing Machine';
  static const String machineTypeConveyor =
      'Conveyor / Material Handling System';
  static const String machineTypeHydraulic = 'Hydraulic / Pneumatic Machine';
  static const String machineTypeOthers = 'Others';

  static const List<String> machineTypes = [
    machineTypeDefibering,
    machineTypeCleaning,
    machineTypeSpinning,
    machineTypeRope,
    machineTypeBristle,
    machineTypeConveyor,
    machineTypeHydraulic,
    machineTypeOthers,
  ];

  // Backward-compatible aliases for FactoryAsset nomenclature
  static const String factoryAssetTypeDefibering = machineTypeDefibering;
  static const String factoryAssetTypeCleaning = machineTypeCleaning;
  static const String factoryAssetTypeSpinning = machineTypeSpinning;
  static const String factoryAssetTypeRope = machineTypeRope;
  static const String factoryAssetTypeBristle = machineTypeBristle;
  static const String factoryAssetTypeConveyor = machineTypeConveyor;
  static const String factoryAssetTypeHydraulic = machineTypeHydraulic;
  static const String factoryAssetTypeOthers = machineTypeOthers;

  static const List<String> factoryAssetTypes = machineTypes;

  /// Normalizes machine/factoryAsset type string to standard catalog type
  static String normalizeMachineType(String? raw) {
    if (raw == null || raw.trim().isEmpty) return machineTypeDefibering;
    final l = raw.trim().toLowerCase();
    if (l.contains('defiber') ||
        l.contains('extraction') ||
        l.contains('decorticator')) {
      return machineTypeDefibering;
    }
    if (l.contains('clean') || l.contains('screener') || l.contains('sieve')) {
      return machineTypeCleaning;
    }
    if (l.contains('spin') || l.contains('yarn')) {
      return machineTypeSpinning;
    }
    if (l.contains('rope') || l.contains('twisting')) {
      return machineTypeRope;
    }
    if (l.contains('bristle') ||
        l.contains('processing') ||
        l.contains('cutter') ||
        l.contains('drying')) {
      return machineTypeBristle;
    }
    if (l.contains('conveyor') ||
        l.contains('material') ||
        l.contains('handling')) {
      return machineTypeConveyor;
    }
    if (l.contains('hydraulic') ||
        l.contains('pneumatic') ||
        l.contains('bale') ||
        l.contains('press')) {
      return machineTypeHydraulic;
    }
    return machineTypeOthers;
  }

  // --- Common FactoryAsset Parts (Available to ALL FactoryAssets) ---
  static const List<String> commonMachineParts = [
    'Bearing',
    'Bearing Housing',
    'Shaft',
    'Pulley',
    'V-Belt',
    'Chain',
    'Sprocket',
    'Coupling',
    'Gear',
    'Gearbox',
    'Gearbox Oil',
    'Grease',
    'Oil Seal',
    'Mechanical Seal',
    'Electric Motor',
    'Motor Bearing',
    'Electrical Cable',
    'Contactor',
    'Relay',
    'Fuse',
    'MCB',
    'Sensor',
    'Limit Switch',
    'Emergency Stop Switch',
    'Push Button',
    'Lubrication Oil',
    'Fasteners',
    'Nut & Bolt',
    'Washer',
    'Welding Rod',
    'Rubber Bush',
    'Rubber Seal',
    'Gasket',
    'Others',
  ];

  // --- Defibering FactoryAsset Parts ---
  static const Map<String, List<String>> defiberingSpareParts = {
    'Rotating & Processing Parts': [
      'Defibering Drum',
      'Drum Shaft',
      'Drum Bearing',
      'Bearing Housing',
      'Rotor',
      'Rotor Shaft',
      'Rotor Blade',
      'Beater',
      'Beater Blade',
      'Knife',
      'Cutting Blade',
      'Hammer',
      'Hammer Set',
      'Screen / Mesh',
      'Sieve',
      'Pulley',
      'V-Belt',
      'Coupling',
      'Chain',
      'Sprocket',
      'Others',
    ],
    'Motor & Electrical': [
      'Electric Motor',
      'Motor Bearing',
      'Motor Coupling',
      'Starter',
      'Contactor',
      'Relay',
      'Overload Relay',
      'MCB',
      'Fuse',
      'Cable',
      'Terminal',
      'Push Button',
      'Emergency Stop Switch',
      'Limit Switch',
      'Others',
    ],
    'Lubrication': [
      'Bearing Grease',
      'Gear Oil',
      'Lubrication Oil',
      'Oil Seal',
      'Mechanical Seal',
      'Others',
    ],
  };

  // --- Cleaning FactoryAsset Parts ---
  static const Map<String, List<String>> cleaningSpareParts = {
    'Cleaning & Roller Parts': [
      'Cleaning Roller',
      'Cleaning Brush',
      'Roller Shaft',
      'Roller Bearing',
      'Bearing Housing',
      'Cleaning Blade',
      'Scraper',
      'Screen',
      'Mesh',
      'Pulley',
      'V-Belt',
      'Chain',
      'Sprocket',
      'Coupling',
      'Others',
    ],
    'Motor & Drive': [
      'Electric Motor',
      'Motor Bearing',
      'Gearbox',
      'Gear',
      'Gearbox Oil',
      'Oil Seal',
      'Grease',
      'Others',
    ],
  };

  // --- Spinning FactoryAsset Parts ---
  static const Map<String, List<String>> spinningSpareParts = {
    'Spinning & Spindle Parts': [
      'Spinning Rotor',
      'Spindle',
      'Spindle Bearing',
      'Spindle Shaft',
      'Bobbin',
      'Yarn Guide',
      'Tensioner',
      'Pulley',
      'V-Belt',
      'Drive Belt',
      'Bearing',
      'Bearing Housing',
      'Gear',
      'Gearbox',
      'Chain',
      'Sprocket',
      'Coupling',
      'Others',
    ],
    'Electrical & Motor': [
      'Electric Motor',
      'Motor Bearing',
      'Carbon Brush',
      'Electrical Contactor',
      'Relay',
      'Sensor',
      'Others',
    ],
  };

  // --- Rope Making FactoryAsset Parts ---
  static const Map<String, List<String>> ropeSpareParts = {
    'Rope & Twisting Parts': [
      'Rope Roller',
      'Rope Drum',
      'Rope Hook',
      'Twisting Head',
      'Spindle',
      'Spindle Bearing',
      'Shaft',
      'Bearing',
      'Bearing Housing',
      'Pulley',
      'V-Belt',
      'Chain',
      'Sprocket',
      'Coupling',
      'Gear',
      'Gearbox',
      'Gearbox Oil',
      'Brake',
      'Brake Lining',
      'Others',
    ],
    'Motor & Drive': ['Electric Motor', 'Motor Bearing', 'Others'],
  };

  // --- Bristle / Fiber Processing FactoryAsset Parts ---
  static const Map<String, List<String>> bristleSpareParts = {
    'Cutting & Processing Parts': [
      'Cutter Blade',
      'Cutting Knife',
      'Brush',
      'Roller',
      'Roller Shaft',
      'Bearing',
      'Bearing Housing',
      'Screen',
      'Mesh',
      'Pulley',
      'Belt',
      'Chain',
      'Sprocket',
      'Gear',
      'Gearbox',
      'Coupling',
      'Others',
    ],
    'Motor & Electrical': [
      'Electric Motor',
      'Motor Bearing',
      'Sensor',
      'Limit Switch',
      'Others',
    ],
  };

  // --- Conveyor Parts ---
  static const Map<String, List<String>> conveyorSpareParts = {
    'Conveyor & Rollers': [
      'Conveyor Belt',
      'Roller',
      'Idler Roller',
      'Drive Roller',
      'Bearing',
      'Bearing Housing',
      'Conveyor Chain',
      'Sprocket',
      'Pulley',
      'V-Belt',
      'Gearbox',
      'Gearbox Oil',
      'Coupling',
      'Belt Tensioner',
      'Belt Scraper',
      'Belt Joint',
      'Others',
    ],
    'Motor & Electrical': [
      'Electric Motor',
      'Motor Bearing',
      'Limit Switch',
      'Others',
    ],
  };

  // --- Hydraulic / Pneumatic FactoryAsset Parts ---
  static const Map<String, List<String>> hydraulicSpareParts = {
    'Hydraulic & Pneumatic Components': [
      'Hydraulic Oil',
      'Hydraulic Pump',
      'Hydraulic Cylinder',
      'Hydraulic Hose',
      'Hydraulic Seal Kit',
      'Hydraulic Valve',
      'Pressure Gauge',
      'Filter',
      'Air Filter',
      'Pneumatic Cylinder',
      'Pneumatic Hose',
      'Solenoid Valve',
      'Air Regulator',
      'Pressure Switch',
      'O-Ring',
      'Seal',
      'Coupling',
      'Others',
    ],
    'Motor & Electrical': [
      'Electric Motor',
      'Motor Bearing',
      'Starter',
      'Contactor',
      'Others',
    ],
  };

  // --- Other FactoryAsset Parts ---
  static const Map<String, List<String>> otherMachineSpareParts = {
    'FactoryAsset Specific Parts': [
      'Shaft',
      'Rollers',
      'Blades',
      'Belts',
      'Gears',
      'Motor',
      'Others',
    ],
  };

  /// Returns categories for a factoryAsset type, always including Common FactoryAsset Parts
  static List<String> getMachineCategories(String? factoryAssetType) {
    final norm = normalizeMachineType(factoryAssetType);
    List<String> specificCats;
    switch (norm) {
      case factoryAssetTypeDefibering:
        specificCats = defiberingSpareParts.keys.toList();
        break;
      case factoryAssetTypeCleaning:
        specificCats = cleaningSpareParts.keys.toList();
        break;
      case factoryAssetTypeSpinning:
        specificCats = spinningSpareParts.keys.toList();
        break;
      case factoryAssetTypeRope:
        specificCats = ropeSpareParts.keys.toList();
        break;
      case factoryAssetTypeBristle:
        specificCats = bristleSpareParts.keys.toList();
        break;
      case factoryAssetTypeConveyor:
        specificCats = conveyorSpareParts.keys.toList();
        break;
      case factoryAssetTypeHydraulic:
        specificCats = hydraulicSpareParts.keys.toList();
        break;
      default:
        specificCats = otherMachineSpareParts.keys.toList();
    }

    return [...specificCats, 'Common Machine Parts', 'Common FactoryAsset Parts', 'Other Categories'];
  }

  /// Returns spare parts for a factoryAsset type and category
  static List<String> getMachineParts(String? factoryAssetType, String? category) {
    if (category == null || category.isEmpty) return ['Others'];
    if (category == 'Common Machine Parts' || category == 'Common FactoryAsset Parts') {
      return commonMachineParts;
    }
    if (category == 'Other Categories') {
      return ['Others'];
    }

    final norm = normalizeMachineType(factoryAssetType);
    Map<String, List<String>> map;
    switch (norm) {
      case factoryAssetTypeDefibering:
        map = defiberingSpareParts;
        break;
      case factoryAssetTypeCleaning:
        map = cleaningSpareParts;
        break;
      case factoryAssetTypeSpinning:
        map = spinningSpareParts;
        break;
      case factoryAssetTypeRope:
        map = ropeSpareParts;
        break;
      case factoryAssetTypeBristle:
        map = bristleSpareParts;
        break;
      case factoryAssetTypeConveyor:
        map = conveyorSpareParts;
        break;
      case factoryAssetTypeHydraulic:
        map = hydraulicSpareParts;
        break;
      default:
        map = otherMachineSpareParts;
    }

    final list = map[category];
    if (list != null && list.isNotEmpty) {
      if (!list.contains('Others')) {
        return [...list, 'Others'];
      }
      return list;
    }
    return ['Others'];
  }

  // Convenience aliases for clarity across modules
  static List<String> getVehicleSparePartCategories(String? vehicleType) =>
      getVehicleCategories(vehicleType);
  static List<String> getVehicleSpareParts(
    String? vehicleType,
    String? category,
  ) => getVehicleParts(vehicleType, category);
  static List<String> getMachineSparePartCategories(String? factoryAssetType) =>
      getMachineCategories(factoryAssetType);
  static List<String> getMachineSpareParts(
    String? factoryAssetType,
    String? category,
  ) => getMachineParts(factoryAssetType, category);
}
