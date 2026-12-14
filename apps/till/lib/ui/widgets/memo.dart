/// Keeps a page's slower answers (whole-list counts, stock worth) until what they depend on changes, so typing in a
/// search runs only the search. One slot a name; a new key replaces the slot's answer.
class Memo {
  final _kept = <String, (Object?, Object?)>{};

  T of<T>(String name, Object? key, T Function() make) {
    final had = _kept[name];
    if (had != null && had.$1 == key) return had.$2 as T;
    final made = make();
    _kept[name] = (key, made);
    return made;
  }
}
