sealed class ForkUpdateState {
  const ForkUpdateState();
}

final class ForkUpdateIdle extends ForkUpdateState {
  const ForkUpdateIdle();
}

final class ForkUpdateChecking extends ForkUpdateState {
  const ForkUpdateChecking({required this.user});

  final bool user;
}

final class ForkUpdatePrompting extends ForkUpdateState {
  const ForkUpdatePrompting();
}

final class ForkUpdateDownloading extends ForkUpdateState {
  const ForkUpdateDownloading(this.tag, {this.received = 0, this.total = 0});

  final String tag;
  final int received;
  final int total;
}

final class ForkUpdateReady extends ForkUpdateState {
  const ForkUpdateReady(this.tag, this.path);

  final String tag;
  final String path;
}
