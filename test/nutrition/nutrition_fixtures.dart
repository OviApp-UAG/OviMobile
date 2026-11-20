// Ingredientes y perfil sintéticos de D4-NUT (ACEPTACION 11.4.5).
// Solo para pruebas: no describen una dieta real.

import 'package:ovimobile/nutrition/formula_calculator.dart';

const ingredientA = NutritionIngredient(
  id: '4001',
  version: 1,
  name: 'Ingrediente A',
  dryMatter: 0.90,
  nutrients: {'PROTEINA': 100, 'ENERGIA': 10},
  priceMxnPerKg: 6,
  synthetic: true,
);

const ingredientB = NutritionIngredient(
  id: '4002',
  version: 1,
  name: 'Ingrediente B',
  dryMatter: 0.90,
  nutrients: {'PROTEINA': 200, 'ENERGIA': 12},
  priceMxnPerKg: 10,
  synthetic: true,
);

const ingredientB2 = NutritionIngredient(
  id: '4002',
  version: 2,
  name: 'Ingrediente B',
  dryMatter: 0.90,
  nutrients: {'PROTEINA': 200, 'ENERGIA': null},
  priceMxnPerKg: 10,
  synthetic: true,
);

const ingredientC = NutritionIngredient(
  id: '4003',
  version: 1,
  name: 'Ingrediente C',
  dryMatter: 0.90,
  nutrients: {'PROTEINA': 150, 'ENERGIA': 11},
  priceMxnPerKg: 8,
  synthetic: true,
);

const qaProfile = NutritionProfile(
  id: '4201',
  version: 1,
  name: 'Perfil QA aritmético',
  synthetic: true,
  limits: [
    NutrientLimit(
      code: 'PROTEINA',
      label: 'Proteína',
      unit: 'g/kg MS',
      min: 130,
      max: 160,
    ),
    NutrientLimit(
      code: 'ENERGIA',
      label: 'Energía',
      unit: 'MJ/kg MS',
      min: 10.5,
      max: 11.5,
    ),
  ],
);

const allIngredients = [ingredientA, ingredientB, ingredientB2, ingredientC];
