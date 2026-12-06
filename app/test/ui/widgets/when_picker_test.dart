import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/ui/widgets/when_picker.dart';

void main() {
  final now = DateTime(2026, 12, 6, 10);

  test('describeWhen names near days and adds the time', () {
    expect(describeWhen(null, null, now), 'No date');
    expect(describeWhen('2026-12-06', null, now), 'Today');
    expect(describeWhen('2026-12-07', '18:00', now), 'Tomorrow, 18:00');
    expect(describeWhen('2026-12-05', null, now), 'Yesterday');
    expect(describeWhen('2026-12-11', '09:30', now), 'Fri 11 Dec, 09:30');
    expect(describeWhen('2027-01-04', null, now), 'Mon 4 Jan 2027');
  });
}
