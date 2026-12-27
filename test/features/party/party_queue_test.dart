import 'package:flutter_test/flutter_test.dart';
import 'package:frank_karaoke/features/party/party_queue.dart';

void main() {
  const a = Song('a', 'First');
  const b = Song('b', 'Second');
  late PartyQueue queue;
  setUp(() => queue = PartyQueue());
  tearDown(() => queue.dispose());

  testWidgets('FIFO, intermission and concurrent requests', (tester) async {
    final loads = <String?>[];
    queue.navigate = () => loads.add(queue.current?.song.videoId);
    queue
      ..add(a)
      ..add(b)
      ..started(1)
      ..ended(1, 93)
      ..ended(1, 20)
      ..add(a);
    expect(queue.snapshot()['score'], 93);
    expect(queue.pending.map((r) => r.song), [b, a]);
    await tester.pump(const Duration(seconds: 4));
    expect(queue.intermission, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(queue.current?.song, b);
    queue
      ..skip(2)
      ..skip(2)
      ..ended(2, 0);
    expect(queue.current?.id, 3);
    queue
      ..started(3)
      ..ended(3, 100);
    await tester.pump(const Duration(seconds: 5));
    expect(loads, ['a', null, 'b', 'a', null, null]);
    expect(queue.intermission, isFalse);
  });

  test(
    'manual selection preserves requests and repeated videos have unique ids',
    () {
      queue
        ..add(a)
        ..add(a)
        ..add(a)
        ..manual('manual')
        ..remove(2)
        ..remove(2);
      expect(queue.current?.song.videoId, 'manual');
      expect(queue.pending.single.id, 3);
      queue
        ..skip(4)
        ..skip(1);
      expect(queue.current?.id, 3);
    },
  );

  testWidgets(
    'loading times out, ads extend the wait and playback cancels it',
    (tester) async {
      queue
        ..add(a)
        ..add(b);
      await tester.pump(const Duration(seconds: 40));
      queue.adPlaying(1);
      await tester.pump(const Duration(seconds: 15));
      expect(queue.current?.id, 1);
      await tester.pump(const Duration(seconds: 30));
      expect(queue.current?.id, 2);
      queue.started(2);
      await tester.pump(const Duration(minutes: 10));
      expect(queue.current?.id, 2);
    },
  );
}
