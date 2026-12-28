import 'dart:async';
import 'dart:collection';

/// Bounded asynchronous FIFO. Closing drains accepted items and discards
/// blocked/new pushes, allowing all waiters to finish.
class Channel<T> {
  final Queue<T> _queue = Queue<T>();
  final Queue<({T item, Completer<void> accepted})> _pending = Queue();

  final int size;

  Channel(this.size) {
    if (size <= 0) {
      throw ArgumentError.value(size, 'size', 'must be positive');
    }
  }

  Completer<void>? _pushCompleter;
  bool _isClosed = false;

  int get currentSize => _queue.length;
  bool get isClosed => _isClosed;

  void _notifyReaders() {
    final completer = _pushCompleter;
    _pushCompleter = null;
    completer?.complete();
  }

  Future<void> push(T item) async {
    if (_isClosed) return;

    if (_queue.length >= size) {
      final accepted = Completer<void>();
      _pending.addLast((item: item, accepted: accepted));
      await accepted.future;
      return;
    }

    _queue.addLast(item);
    _notifyReaders();
  }

  Future<T?> pop() async {
    while (_queue.isEmpty) {
      if (_isClosed) return null;
      _pushCompleter ??= Completer<void>();
      await _pushCompleter!.future;
    }

    final item = _queue.removeFirst();
    // Promote exactly one waiting writer into the newly freed slot before
    // yielding; concurrent writers cannot all race into the same slot.
    if (!_isClosed && _pending.isNotEmpty) {
      final pending = _pending.removeFirst();
      _queue.addLast(pending.item);
      pending.accepted.complete();
      _notifyReaders();
    }
    return item;
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _notifyReaders();
    while (_pending.isNotEmpty) {
      _pending.removeFirst().accepted.complete();
    }
  }
}
