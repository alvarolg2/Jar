import 'package:flutter_test/flutter_test.dart';
import 'package:jar/app/app.locator.dart';

import '../helpers/test_helpers.dart';

void main() {
  group('HomeViewmodelTest -', () {
    setUp(() => registerServices());
    tearDown(() => locator.reset());

    // TODO(#9): completar mocks de LocaleService/WarehouseRepository/
    // PalletRepository y DatabaseService para poder instanciar el ViewModel.
    group('showBottomSheet -', () {});
  });
}
