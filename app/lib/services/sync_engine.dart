import 'package:focus_tasks/data/repositories/sync_repository.dart';
import 'package:focus_tasks/services/sync_api.dart';

/// What one sync pass did.
typedef SyncReport = ({int pushed, int pulled});

/// One sync pass: push dirty rows → pull since the cursor → apply → repeat
/// while the server says there's more (CLAUDE.md §4).
class SyncEngine {
  new(this._repo, this._api, {this.batchSize = 500, this.afterPull});

  final SyncRepository _repo;
  final SyncApi _api;
  final int batchSize;

  /// Runs after pulling (the app re-checks its default list here).
  final Future<void> Function()? afterPull;

  Future<SyncReport> run() async {
    // First sync of this device with a server that already has data: adopt
    // the server's default list instead of uploading a second "Tasks".
    if (await _repo.cursor() == 0) {
      final peek = await _api.pull(0, limit: 1);
      if (peek.changes.isNotEmpty) await _repo.dropPristineLocalDefault();
    }

    var pushed = 0;
    var driftRejected = 0;
    // Push in batches until nothing dirty is left (or no progress is made:
    // rows rejected for clock drift stay dirty).
    for (var round = 0; round < 1000; round++) {
      final batch = await _repo.dirtyChanges(limit: batchSize);
      if (batch.isEmpty) break;
      final response = await _api.push(batch);
      final drift = await _repo.recordPushResult(batch, response);
      pushed += response.accepted.length;
      driftRejected += drift.length;
      if (drift.length == batch.length || batch.length < batchSize) break;
    }

    var pulled = 0;
    var since = await _repo.cursor();
    for (var page = 0; page < 100000; page++) {
      final response = await _api.pull(since, limit: batchSize);
      pulled += await _repo.applyRemote(response.changes);
      since = response.nextSince;
      await _repo.setCursor(since);
      if (!response.more) break;
    }
    await afterPull?.call();

    if (driftRejected > 0) {
      throw SyncException(
        SyncErrorKind.clockDrift,
        "$driftRejected change(s) were refused because this PC's clock is "
        'ahead of the server. Check the date and time settings.',
      );
    }
    return (pushed: pushed, pulled: pulled);
  }
}
