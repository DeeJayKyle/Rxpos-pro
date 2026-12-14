import 'package:flutter_test/flutter_test.dart';
import 'package:rxpos_pro/sync/rxpos_link.dart';

void main() {
  test('the network is guessed from the number as the RxPOS apps guess it', () {
    expect(rxposNetwork('0772123456'), 'mtn');
    expect(rxposNetwork('0782123456'), 'mtn');
    expect(rxposNetwork('0752123456'), 'airtel');
    expect(rxposNetwork('0702123456'), 'airtel');
    expect(rxposNetwork('+256 744 123456'), 'airtel');
    expect(rxposNetwork('256392123456'), 'mtn');
  });

  test('a number is written the way the networks want it', () {
    expect(rxposPhone('0772 123 456'), '256772123456');
    expect(rxposPhone('+256-772-123456'), '256772123456');
    expect(rxposPhone('772123456'), '256772123456');
  });
}
