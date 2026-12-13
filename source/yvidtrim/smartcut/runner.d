/**
 * Async smart-cut process runner, ffmpeg progress parser, and event queue.
 */
module yvidtrim.smartcut.runner;

import core.atomic : atomicLoad, atomicOp, atomicStore;
import core.sync.mutex : Mutex;
import core.thread : Thread;
import std.array : Appender;
import std.process : Pid;
import yvidtrim.media.probe : formatTimestampMs;
import yvidtrim.smartcut.planner :
  formatConcatManifest,
  SmartCutPlan,
  SmartCutStep;

/// Execution lifecycle status of an export job.
enum ExportStatus {
  idle,
  running,
  succeeded,
  failed,
  cancelled,
}

/// Progress metrics parsed from a single ffmpeg stderr or `-progress` line.
struct ParsedProgress {
  bool hasTime;
  long timeUs;
  long frame = -1;
  double fps = 0.0;
  string speed;
}

/// Coalesced export state and newly produced output lines for the GUI thread.
struct ExportSnapshot {
  ExportStatus status = ExportStatus.idle;
  double overallProgress = 0.0;
  size_t stepIndex;
  size_t stepCount;
  string stepDescription;
  string progressText;
  string outputPath;
  int exitCode;
  string errorMessage;
  string[] newLines;
}

/// Parses ffmpeg stderr status or `-progress` lines (`time=`, `out_time_us=`).
ParsedProgress parseFfmpegProgressLine(string line) {
  ParsedProgress res;
  const string outUsVal = extractFieldValue(line, "out_time_us=");
  if (outUsVal.length > 0) {
    long us = 0;
    if (parseNonNegLong(outUsVal, us)) {
      res.hasTime = true;
      res.timeUs = us;
    }
  }
  if (!res.hasTime) {
    string timeVal = extractFieldValue(line, "time=");
    if (timeVal.length == 0) {
      timeVal = extractFieldValue(line, "out_time=");
    }
    if (timeVal.length > 0) {
      long us = 0;
      if (parseClockTimestampUs(timeVal, us)) {
        res.hasTime = true;
        res.timeUs = us;
      }
    }
  }
  const string frameVal = extractFieldValue(line, "frame=");
  if (frameVal.length > 0) {
    long fr = 0;
    if (parseNonNegLong(frameVal, fr)) {
      res.frame = fr;
    }
  }
  const string fpsVal = extractFieldValue(line, "fps=");
  if (fpsVal.length > 0) {
    double f = 0.0;
    if (parseNonNegDouble(fpsVal, f)) {
      res.fps = f;
    }
  }
  const string speedVal = extractFieldValue(line, "speed=");
  if (speedVal.length > 0 && speedVal != "N/A") {
    res.speed = speedVal;
  }
  return res;
}

/// Computes normalized `[0.0 .. 1.0]` progress weighted by step duration.
double computeWeightedProgress(
  const(SmartCutStep)[] steps,
  size_t stepIndex,
  double stepFraction
) {
  import std.algorithm : clamp;

  if (steps.length == 0) {
    return 0.0;
  }
  if (stepIndex >= steps.length) {
    return 1.0;
  }
  const double frac = clamp(stepFraction, 0.0, 1.0);
  long totalDur = 0;
  foreach (ref st; steps) {
    if (st.durUs > 0) {
      totalDur += st.durUs;
    }
  }
  if (totalDur <= 0) {
    return clamp(
      (cast(double)stepIndex + frac) / cast(double)steps.length, 0.0, 1.0
    );
  }
  long completedDur = 0;
  foreach (i; 0 .. stepIndex) {
    if (steps[i].durUs > 0) {
      completedDur += steps[i].durUs;
    }
  }
  const long curDur = steps[stepIndex].durUs > 0 ? steps[stepIndex].durUs : 0;
  const double numer = cast(double)completedDur + cast(double)curDur * frac;
  return clamp(numer / cast(double)totalDur, 0.0, 1.0);
}

/**
 * Thread-safe queue delivering export progress snapshots and output lines to
 * the main GUI thread using coalesced `onWake` notifications.
 */
final class ExportEventQueue {
public:
  @disable this();

  /// Creates a queue invoking `onWake` (must not be null) outside its lock.
  this(void delegate() nothrow onWake) {
    assert(onWake !is null, "onWake must not be null");
    fMutex = new Mutex();
    fOnWake = onWake;
  }

  invariant {
    assert(fMutex !is null);
    assert(fOnWake !is null);
  }

  /// Resets state for a newly started export targeting `outputPath`.
  void reset(string outputPath, size_t stepCount) {
    fMutex.lock();
    scope (exit) fMutex.unlock();
    fSnapshot = ExportSnapshot.init;
    fSnapshot.status = ExportStatus.running;
    fSnapshot.outputPath = outputPath;
    fSnapshot.stepCount = stepCount;
    fWakePending = false;
  }

  /// Appends a log line and optionally updates progress, waking GUI once.
  void pushStepUpdate(
    string line,
    bool hasProgress,
    size_t stepIndex,
    string stepDescription,
    double overallProgress,
    string progressText
  ) {
    bool shouldWake = false;
    {
      fMutex.lock();
      scope (exit) fMutex.unlock();
      if (line.length > 0) {
        fSnapshot.newLines ~= line;
      }
      if (hasProgress && fSnapshot.status == ExportStatus.running) {
        fSnapshot.stepIndex = stepIndex;
        fSnapshot.stepDescription = stepDescription;
        fSnapshot.overallProgress = overallProgress;
        fSnapshot.progressText = progressText;
      }
      if (!fWakePending) {
        fWakePending = true;
        shouldWake = true;
      }
    }
    if (shouldWake) {
      fOnWake();
    }
  }

  /// Marks the export cancelled immediately from any thread.
  void markCancelled() {
    bool shouldWake = false;
    {
      fMutex.lock();
      scope (exit) fMutex.unlock();
      if (fSnapshot.status == ExportStatus.running
          || fSnapshot.status == ExportStatus.idle) {
        fSnapshot.status = ExportStatus.cancelled;
        fSnapshot.progressText = "Cancelled";
      }
      if (!fWakePending) {
        fWakePending = true;
        shouldWake = true;
      }
    }
    if (shouldWake) {
      fOnWake();
    }
  }

  /// Records terminal status (`succeeded`, `failed`, or `cancelled`).
  void finish(
    ExportStatus status,
    int exitCode,
    string errorMessage,
    string progressText
  ) {
    bool shouldWake = false;
    {
      fMutex.lock();
      scope (exit) fMutex.unlock();
      if (fSnapshot.status != ExportStatus.cancelled
          || status == ExportStatus.cancelled) {
        fSnapshot.status = status;
        fSnapshot.exitCode = exitCode;
        fSnapshot.errorMessage = errorMessage;
        fSnapshot.progressText = progressText;
        if (status == ExportStatus.succeeded) {
          fSnapshot.overallProgress = 1.0;
        }
      }
      if (!fWakePending) {
        fWakePending = true;
        shouldWake = true;
      }
    }
    if (shouldWake) {
      fOnWake();
    }
  }

  /// Main thread: drains accumulated `newLines` and resets `wakePending`.
  ExportSnapshot drain() {
    fMutex.lock();
    scope (exit) fMutex.unlock();
    ExportSnapshot snap = fSnapshot;
    fSnapshot.newLines = null;
    fWakePending = false;
    return snap;
  }

  /// Thread-safe query of the current `ExportStatus`.
  ExportStatus getCurrentStatus() {
    fMutex.lock();
    scope (exit) fMutex.unlock();
    return fSnapshot.status;
  }

private:
  Mutex fMutex;
  void delegate() nothrow fOnWake;
  ExportSnapshot fSnapshot;
  bool fWakePending;
}

/// Runs a `SmartCutPlan` sequentially on a background daemon thread.
final class ExportRunner {
public:
  @disable this();

  /// Creates a runner publishing progress and logs to `queue` (non-null).
  this(ExportEventQueue queue) {
    assert(queue !is null, "queue must not be null");
    fQueue = queue;
    fStateMutex = new Mutex();
    fPidMutex = new Mutex();
  }

  invariant {
    assert(fQueue !is null);
    assert(fStateMutex !is null);
    assert(fPidMutex !is null);
  }

  /// Starts executing `plan` asynchronously on a daemon worker thread.
  void start(SmartCutPlan plan) {
    waitForCompletion();
    atomicStore(fCancelRequested, false);
    fQueue.reset(plan.outputPath, plan.steps.length);

    fStateMutex.lock();
    scope (exit) fStateMutex.unlock();
    fPlan = plan;
    auto worker = new Thread(&workerEntry);
    worker.isDaemon = true;
    fWorker = worker;
    worker.start();
  }

  /// Signals cancellation and kills any active child process.
  void requestCancel() {
    atomicStore(fCancelRequested, true);
    fQueue.markCancelled();
    Pid active = null;
    {
      fPidMutex.lock();
      scope (exit) fPidMutex.unlock();
      active = fActivePid;
    }
    if (active !is null) {
      terminateChild(active);
    }
  }

  /// Joins the background worker thread if one is running.
  void waitForCompletion() {
    Thread worker = null;
    {
      fStateMutex.lock();
      scope (exit) fStateMutex.unlock();
      worker = fWorker;
      fWorker = null;
    }
    if (worker !is null) {
      worker.join(false);
    }
  }

private:
  ExportEventQueue fQueue;
  Mutex fStateMutex;
  Mutex fPidMutex;
  Thread fWorker;
  SmartCutPlan fPlan;
  Pid fActivePid;
  shared bool fCancelRequested;

  void workerEntry() {
    SmartCutPlan plan;
    {
      fStateMutex.lock();
      scope (exit) fStateMutex.unlock();
      plan = fPlan;
    }
    try {
      executePlan(plan);
    } catch (Throwable t) {
      if (atomicLoad(fCancelRequested)) {
        fQueue.finish(ExportStatus.cancelled, -1, "", "Cancelled");
      } else {
        fQueue.finish(
          ExportStatus.failed, -1, t.msg, "Failed (unexpected error)"
        );
      }
    }
  }

  void executePlan(in SmartCutPlan plan) {
    import std.format : format;

    if (plan.steps.length == 0) {
      fQueue.finish(
        ExportStatus.failed, -1, "Empty export plan", "Failed (no steps)"
      );
      return;
    }

    string tmpDir;
    scope (exit) removeTempDirQuietly(tmpDir);
    if (plan.tempDirName.length > 0) {
      tmpDir = createUniqueTempDir(plan.tempDirName);
      if (plan.concatEntries.length > 0) {
        writeConcatManifest(tmpDir, plan.concatEntries);
      }
    }

    foreach (idx, ref step; plan.steps) {
      if (atomicLoad(fCancelRequested)) {
        fQueue.finish(ExportStatus.cancelled, -1, "", "Cancelled");
        return;
      }
      const StepOutcome outcome = runStep(plan, idx, step, tmpDir);
      if (atomicLoad(fCancelRequested)) {
        fQueue.finish(
          ExportStatus.cancelled, outcome.exitCode, "", "Cancelled"
        );
        return;
      }
      if (!outcome.ok) {
        const string pText = format("Failed (exit code %d)", outcome.exitCode);
        fQueue.finish(
          ExportStatus.failed, outcome.exitCode, outcome.errMsg, pText
        );
        return;
      }
      const double doneProg = computeWeightedProgress(plan.steps, idx, 1.0);
      fQueue.pushStepUpdate(
        "", true, idx, step.description, doneProg,
        formatStepDoneText(plan.steps.length, idx, doneProg)
      );
    }

    fQueue.finish(
      ExportStatus.succeeded, 0, "", "Done: " ~ plan.outputPath
    );
  }

  StepOutcome runStep(
    in SmartCutPlan plan,
    size_t stepIdx,
    in SmartCutStep step,
    string tmpDir
  ) {
    import std.process : pipeProcess, ProcessException, Redirect, wait;

    const double baseProg = computeWeightedProgress(plan.steps, stepIdx, 0.0);
    fQueue.pushStepUpdate(
      "[" ~ step.description ~ "]", true, stepIdx, step.description,
      baseProg, formatStepStartText(plan.steps.length, stepIdx, baseProg)
    );

    const string[] argv = substituteTempDir(step.argv, tmpDir);
    try {
      auto pipes = pipeProcess(
        argv, Redirect.stdin | Redirect.stdout | Redirect.stderrToStdout
      );
      try {
        pipes.stdin.close();
      } catch (Exception) {
      }
      if (!registerActivePid(pipes.pid)) {
        terminateChild(pipes.pid);
        const int rc = wait(pipes.pid);
        return StepOutcome(false, rc, "Cancelled");
      }

      const string lastLine = streamChildOutput(
        pipes.stdout.fileno(), plan, stepIdx, step
      );
      clearActivePid();
      const int rc = wait(pipes.pid);
      if (rc != 0) {
        const string err = lastLine.length > 0
          ? lastLine
          : "Process exited with non-zero status";
        return StepOutcome(false, rc, err);
      }
      return StepOutcome(true, 0, "");
    } catch (ProcessException ex) {
      clearActivePid();
      return StepOutcome(false, -1, ex.msg);
    }
  }

  bool registerActivePid(Pid pid) {
    fPidMutex.lock();
    scope (exit) fPidMutex.unlock();
    if (atomicLoad(fCancelRequested)) {
      return false;
    }
    fActivePid = pid;
    return true;
  }

  void clearActivePid() {
    fPidMutex.lock();
    scope (exit) fPidMutex.unlock();
    fActivePid = null;
  }

  string streamChildOutput(
    int fd,
    in SmartCutPlan plan,
    size_t stepIdx,
    in SmartCutStep step
  ) {
    import core.stdc.errno : EINTR, errno;
    import core.sys.posix.unistd : posixRead = read;

    Appender!(char[]) lineBuf;
    string lastLine;
    ubyte[1024] chunk = void;
    while (true) {
      const ptrdiff_t n = posixRead(fd, chunk.ptr, chunk.length);
      if (n > 0) {
        consumeChunk(
          cast(const(char)[])chunk[0 .. n], lineBuf, lastLine,
          plan, stepIdx, step
        );
      } else if (n == 0) {
        break;
      } else {
        if (errno == EINTR) {
          continue;
        }
        break;
      }
    }
    if (lineBuf.data.length > 0) {
      const string finalLine = lineBuf.data.idup;
      emitOutputLine(finalLine, lastLine, plan, stepIdx, step);
    }
    return lastLine;
  }

  void consumeChunk(
    const(char)[] bytes,
    ref Appender!(char[]) lineBuf,
    ref string lastLine,
    in SmartCutPlan plan,
    size_t stepIdx,
    in SmartCutStep step
  ) {
    foreach (char c; bytes) {
      if (c == '\r' || c == '\n') {
        if (lineBuf.data.length > 0) {
          const string line = lineBuf.data.idup;
          lineBuf.clear();
          emitOutputLine(line, lastLine, plan, stepIdx, step);
        }
      } else {
        lineBuf.put(c);
      }
    }
  }

  void emitOutputLine(
    string line,
    ref string lastLine,
    in SmartCutPlan plan,
    size_t stepIdx,
    in SmartCutStep step
  ) {
    import std.algorithm : clamp;

    lastLine = line;
    const ParsedProgress parsed = parseFfmpegProgressLine(line);
    if (parsed.hasTime) {
      const double stepFrac = step.durUs > 0
        ? clamp(cast(double)parsed.timeUs / cast(double)step.durUs, 0.0, 1.0)
        : 0.0;
      const double overall = computeWeightedProgress(
        plan.steps, stepIdx, stepFrac
      );
      const string pText = formatProgressText(overall, parsed, step.durUs);
      fQueue.pushStepUpdate(
        line, true, stepIdx, step.description, overall, pText
      );
    } else {
      fQueue.pushStepUpdate(line, false, stepIdx, step.description, 0.0, "");
    }
  }
}

private:

shared ulong gTempDirSeq;

struct StepOutcome {
  bool ok;
  int exitCode;
  string errMsg;
}

void terminateChild(Pid pid) {
  import std.process : kill;

  try {
    kill(pid);
  } catch (Exception) {
  }
}

string createUniqueTempDir(string prefix) {
  import std.conv : to;
  import std.file : exists, mkdirRecurse;
  import std.path : buildPath;
  import std.process : thisProcessID;

  const string baseTemp = resolveTempBaseDir();
  const int procId = thisProcessID();
  while (true) {
    const ulong seq = atomicOp!"+="(gTempDirSeq, 1);
    const string name =
      prefix ~ "-" ~ to!string(procId) ~ "-" ~ to!string(seq);
    const string candidate = buildPath(baseTemp, name);
    if (!exists(candidate)) {
      mkdirRecurse(candidate);
      return candidate;
    }
  }
}

string resolveTempBaseDir() {
  import std.file : tempDir;

  return tempDir();
}

void writeConcatManifest(string tmpDir, const(string)[] entries) {
  import std.file : write;
  import std.path : buildPath;

  write(buildPath(tmpDir, "manifest.txt"), formatConcatManifest(entries));
}

void removeTempDirQuietly(string tmpDir) {
  import std.file : exists, rmdirRecurse;

  if (tmpDir.length == 0 || !exists(tmpDir)) {
    return;
  }
  try {
    rmdirRecurse(tmpDir);
  } catch (Exception) {
  }
}

string[] substituteTempDir(const(string)[] argv, string tmpDir) {
  import std.array : replace;

  string[] outArgv;
  outArgv.reserve(argv.length);
  foreach (arg; argv) {
    if (tmpDir.length > 0) {
      outArgv ~= replace(arg, "<tmpdir>", tmpDir);
    } else {
      outArgv ~= arg;
    }
  }
  return outArgv;
}

string formatStepStartText(size_t stepCount, size_t stepIdx, double prog) {
  import std.format : format;

  const int pct = cast(int)(prog * 100.0 + 0.5);
  return format("Step %d/%d (%d%%)", stepIdx + 1, stepCount, pct);
}

string formatStepDoneText(size_t stepCount, size_t stepIdx, double prog) {
  import std.format : format;

  const int pct = cast(int)(prog * 100.0 + 0.5);
  return format("Completed step %d/%d (%d%%)", stepIdx + 1, stepCount, pct);
}

string formatProgressText(
  double overall,
  in ParsedProgress parsed,
  long stepDurUs
) {
  import std.format : format;

  const int pct = cast(int)(overall * 100.0 + 0.5);
  const string curStr = formatTimestampMs(parsed.timeUs);
  const string totStr =
    stepDurUs > 0 ? formatTimestampMs(stepDurUs) : "--:--:--.---";
  string text = format("%d%%  %s / %s", pct, curStr, totStr);
  if (parsed.speed.length > 0) {
    text ~= "  speed " ~ parsed.speed;
  }
  return text;
}

string extractFieldValue(string line, string key) {
  size_t pos = 0;
  while (pos + key.length <= line.length) {
    if (line[pos .. pos + key.length] == key
        && (pos == 0 || isFieldSep(line[pos - 1]))) {
      size_t valStart = pos + key.length;
      while (valStart < line.length && isFieldSep(line[valStart])) {
        ++valStart;
      }
      size_t valEnd = valStart;
      while (valEnd < line.length && !isFieldSep(line[valEnd])) {
        ++valEnd;
      }
      return line[valStart .. valEnd];
    }
    ++pos;
  }
  return "";
}

bool isFieldSep(char c) {
  return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

bool parseNonNegLong(string s, ref long result) {
  if (s.length == 0) {
    return false;
  }
  long val = 0;
  foreach (char c; s) {
    if (c < '0' || c > '9') {
      return false;
    }
    if (val > (long.max - (c - '0')) / 10) {
      return false;
    }
    val = val * 10 + (c - '0');
  }
  result = val;
  return true;
}

bool parseNonNegDouble(string s, ref double result) {
  import std.conv : ConvException, to;

  if (s.length == 0 || s[0] < '0' || s[0] > '9') {
    return false;
  }
  foreach (char c; s) {
    if ((c < '0' || c > '9') && c != '.') {
      return false;
    }
  }
  try {
    result = to!double(s);
    return true;
  } catch (ConvException) {
    return false;
  }
}

bool parseClockTimestampUs(string s, ref long result) {
  import std.string : indexOf;

  if (s.length < 7 || s[0] == '-') {
    return false;
  }
  const ptrdiff_t c1 = indexOf(s, ':');
  if (c1 <= 0) {
    return false;
  }
  const ptrdiff_t c2 = indexOf(s[c1 + 1 .. $], ':');
  if (c2 <= 0) {
    return false;
  }
  const string hhStr = s[0 .. c1];
  const string mmStr = s[c1 + 1 .. c1 + 1 + c2];
  const string ssFull = s[c1 + 1 + c2 + 1 .. $];

  long hh = 0;
  long mm = 0;
  if (!parseNonNegLong(hhStr, hh) || !parseNonNegLong(mmStr, mm)
      || mm >= 60) {
    return false;
  }

  const ptrdiff_t dot = indexOf(ssFull, '.');
  const string ssStr = dot >= 0 ? ssFull[0 .. dot] : ssFull;
  long ss = 0;
  if (!parseNonNegLong(ssStr, ss) || ss >= 60) {
    return false;
  }

  long fracUs = 0;
  if (dot >= 0) {
    const string fracStr = ssFull[dot + 1 .. $];
    if (fracStr.length == 0) {
      return false;
    }
    long mult = 100_000;
    foreach (i, char c; fracStr) {
      if (c < '0' || c > '9') {
        return false;
      }
      if (i < 6) {
        fracUs += (c - '0') * mult;
        mult /= 10;
      }
    }
  }
  result = ((hh * 3600 + mm * 60 + ss) * 1_000_000) + fracUs;
  return true;
}

version (unittest) {
  import core.time : msecs;
  import std.algorithm : canFind;
  import std.math : abs;

  bool approxEqual(double a, double b) {
    return abs(a - b) < 1e-6;
  }
}

unittest {
  const auto p1 = parseFfmpegProgressLine(
    "frame=  120 fps= 60.5 q=28.0 size=   1024kB time=00:01:23.45 "
    ~ "bitrate= 100.5kbits/s speed= 4.23x"
  );
  assert(p1.hasTime);
  assert(p1.timeUs == 83_450_000);
  assert(p1.frame == 120);
  assert(approxEqual(p1.fps, 60.5));
  assert(p1.speed == "4.23x");

  const auto p2 = parseFfmpegProgressLine("out_time_us=1234567");
  assert(p2.hasTime);
  assert(p2.timeUs == 1_234_567);

  const auto p3 = parseFfmpegProgressLine("out_time=00:00:05.500000");
  assert(p3.hasTime);
  assert(p3.timeUs == 5_500_000);

  const auto pBad1 = parseFfmpegProgressLine("time=N/A speed=N/A");
  assert(!pBad1.hasTime);
  assert(pBad1.speed.length == 0);

  const auto pBad2 = parseFfmpegProgressLine("time=-00:00:00.01");
  assert(!pBad2.hasTime);

  const auto pBad3 = parseFfmpegProgressLine("frame=abc time=12:99:00.00");
  assert(!pBad3.hasTime);
  assert(pBad3.frame == -1);
}

unittest {
  const SmartCutStep[] steps = [
    SmartCutStep("head", ["echo"], 2_000_000),
    SmartCutStep("body", ["echo"], 6_000_000),
    SmartCutStep("concat", ["echo"], 8_000_000),
  ];
  assert(approxEqual(computeWeightedProgress(steps, 0, 0.0), 0.0));
  assert(approxEqual(computeWeightedProgress(steps, 0, 0.5), 0.0625));
  assert(approxEqual(computeWeightedProgress(steps, 1, 0.0), 0.125));
  assert(approxEqual(computeWeightedProgress(steps, 1, 0.5), 0.3125));
  assert(approxEqual(computeWeightedProgress(steps, 2, 0.5), 0.75));
  assert(approxEqual(computeWeightedProgress(steps, 2, 1.0), 1.0));

  const SmartCutStep[] zeroSteps = [
    SmartCutStep("a", ["echo"], 0),
    SmartCutStep("b", ["echo"], 0),
  ];
  assert(approxEqual(computeWeightedProgress(zeroSteps, 0, 0.5), 0.25));
  assert(approxEqual(computeWeightedProgress(zeroSteps, 1, 0.5), 0.75));
}

unittest {
  import std.file : exists;
  import std.string : startsWith;

  shared int wakeCount = 0;
  auto queue = new ExportEventQueue(() nothrow {
    atomicOp!"+="(wakeCount, 1);
  });
  auto runner = new ExportRunner(queue);

  // Multi-step success with <tmpdir> manifest + \r and \n progress streaming.
  SmartCutPlan okPlan;
  okPlan.mode = SmartCutPlan.Mode.hybridSmartCut;
  okPlan.outputPath = "/tmp/out.mp4";
  okPlan.tempDirName = "yvidtrim_ut_ok";
  okPlan.concatEntries = ["part_a.ts", "part_b.ts"];
  okPlan.steps = [
    SmartCutStep(
      "Step 1",
      [
        "/bin/sh", "-c",
        "printf 'frame=10 time=00:00:01.00 speed=2.0x\\r'; "
        ~ "echo 'out_time_us=2000000'; "
        ~ "printf 'TMPDIR=%s\\n' '<tmpdir>'; "
        ~ "cat '<tmpdir>/manifest.txt'",
      ],
      2_000_000
    ),
    SmartCutStep(
      "Step 2",
      ["/bin/sh", "-c", "echo 'done step 2'"],
      2_000_000
    ),
  ];
  runner.start(okPlan);
  runner.waitForCompletion();

  const ExportSnapshot snap = queue.drain();
  assert(snap.status == ExportStatus.succeeded);
  assert(snap.exitCode == 0);
  assert(approxEqual(snap.overallProgress, 1.0));
  assert(canFind(snap.newLines, "frame=10 time=00:00:01.00 speed=2.0x"));
  assert(canFind(snap.newLines, "out_time_us=2000000"));
  assert(canFind(snap.newLines, "file 'part_a.ts'"));
  assert(canFind(snap.newLines, "file 'part_b.ts'"));
  assert(canFind(snap.newLines, "done step 2"));
  assert(atomicLoad(wakeCount) > 0);
  string createdTmp;
  foreach (ln; snap.newLines) {
    if (ln.startsWith("TMPDIR=")) {
      createdTmp = ln["TMPDIR=".length .. $];
    }
  }
  assert(createdTmp.length > 0);
  assert(!exists(createdTmp));
}

unittest {
  // Non-zero exit code and ProcessException failure handling.
  auto queue = new ExportEventQueue(() nothrow {});
  auto runner = new ExportRunner(queue);

  SmartCutPlan failPlan;
  failPlan.outputPath = "/tmp/fail.mp4";
  failPlan.steps = [
    SmartCutStep(
      "Fail step",
      ["/bin/sh", "-c", "echo 'bad codec parameter' >&2; exit 7"],
      1_000_000
    ),
  ];
  runner.start(failPlan);
  runner.waitForCompletion();
  const ExportSnapshot failSnap = queue.drain();
  assert(failSnap.status == ExportStatus.failed);
  assert(failSnap.exitCode == 7);
  assert(canFind(failSnap.errorMessage, "bad codec parameter"));

  SmartCutPlan missingExePlan;
  missingExePlan.outputPath = "/tmp/missing.mp4";
  missingExePlan.steps = [
    SmartCutStep(
      "Missing binary",
      ["/nonexistent/yvidtrim_missing_bin_12345"],
      1_000_000
    ),
  ];
  runner.start(missingExePlan);
  runner.waitForCompletion();
  const ExportSnapshot missSnap = queue.drain();
  assert(missSnap.status == ExportStatus.failed);
  assert(missSnap.errorMessage.length > 0);
}

unittest {
  // Mid-run cancellation kills active child process and sets cancelled status.
  auto queue = new ExportEventQueue(() nothrow {});
  auto runner = new ExportRunner(queue);

  SmartCutPlan slowPlan;
  slowPlan.outputPath = "/tmp/cancel.mp4";
  slowPlan.tempDirName = "yvidtrim_ut_cancel";
  slowPlan.concatEntries = ["part.ts"];
  slowPlan.steps = [
    SmartCutStep(
      "Slow step",
      ["/bin/sh", "-c", "echo 'started'; exec sleep 30"],
      10_000_000
    ),
  ];
  runner.start(slowPlan);
  foreach (_; 0 .. 100) {
    const ExportSnapshot s = queue.drain();
    if (canFind(s.newLines, "started")) {
      break;
    }
    Thread.sleep(10.msecs);
  }
  runner.requestCancel();
  runner.waitForCompletion();
  const ExportSnapshot cancelSnap = queue.drain();
  assert(cancelSnap.status == ExportStatus.cancelled);
}

version (unittest) {
  import std.typecons : Nullable;

  /**
   * Exports `input` from `markInUs` to `markOutUs` to `outPath` with the
   * real planner and ffmpeg, and returns the plan mode, or null when the
   * ffmpeg CLI is unavailable.
   */
  Nullable!(SmartCutPlan.Mode) exportWithFfmpeg(
    string input,
    string outPath,
    long markInUs,
    long markOutUs
  ) {
    import yvidtrim.media.probe : probeMediaFile, ProbeResult;
    import yvidtrim.smartcut.planner : buildSmartCutPlan, SmartCutRequest;

    if (!hasFfmpegCli()) {
      return Nullable!(SmartCutPlan.Mode).init;
    }
    ProbeResult pr = probeMediaFile(input);
    assert(pr.ok, pr.errorMessage);
    SmartCutPlan plan = buildSmartCutPlan(
      SmartCutRequest()
        .withMediaInfo(pr.info)
        .withKeyframes(pr.keyframes)
        .withInputPath(input)
        .withOutputPath(outPath)
        .withMarkInUs(markInUs)
        .withMarkOutUs(markOutUs)
    );
    auto queue = new ExportEventQueue(() nothrow {});
    auto runner = new ExportRunner(queue);
    runner.start(plan);
    runner.waitForCompletion();
    const ExportSnapshot snap = queue.drain();
    assert(snap.status == ExportStatus.succeeded, snap.errorMessage);
    return Nullable!(SmartCutPlan.Mode)(plan.mode);
  }

  bool hasFfmpegCli() {
    import std.process : execute;

    try {
      return execute(["ffmpeg", "-version"]).status == 0
        && execute(["ffprobe", "-version"]).status == 0;
    } catch (Exception) {
      return false;
    }
  }

  /// Number of decoded frames of the first video stream of `path`.
  long countVideoFrames(string path) {
    import std.ascii : isDigit;
    import std.conv : to;
    import std.process : execute;
    import std.algorithm.searching : until;

    const res = execute([
      "ffprobe", "-v", "error", "-select_streams", "v:0", "-count_frames",
      "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", path,
    ]);
    assert(res.status == 0, res.output);
    return to!long(res.output.until!(c => !isDigit(c)));
  }

  /// ffmpeg's errors when decoding `path`, e.g. non-monotonic dts.
  string decodeErrors(string path) {
    import std.process : execute;

    const res = execute(
      ["ffmpeg", "-v", "error", "-i", path, "-f", "null", "-"]
    );
    return res.status == 0 ? res.output : "exit status != 0\n" ~ res.output;
  }
}

unittest {
  // Real smart-cut exports keep exactly the marked frames. The copied part is
  // cut by packet count and the dropped leading pictures of an open-GOP
  // keyframe must not be counted: this relies on ffmpeg counting `-frames`
  // after the bitstream filters (true for ffmpeg 6.1), which this catches.
  import std.file : mkdirRecurse, rmdirRecurse, tempDir;
  import std.path : buildPath;
  import std.process : thisProcessID;
  import std.conv : to;

  const string dir = buildPath(
    tempDir(), "yvidtrim_ut_smartcut_" ~ to!string(thisProcessID())
  );
  mkdirRecurse(dir);
  scope (exit) rmdirRecurse(dir);

  struct Case {
    string input;
    long inUs;
    long outUs;
    SmartCutPlan.Mode mode;
    long frames;
  }

  const hevc = "test-samples/rotated270_hevc_aac_10s.mp4";
  const h264 = "test-samples/long_h264_bframes_aac_35s.mp4";
  const Case[] cases = [
    // Head + body + tail; HEVC open-GOP keyframes at 2 s and 6 s.
    Case(hevc, 1_000_000, 7_000_000, SmartCutPlan.Mode.hybridSmartCut, 151),
    // Starts on a keyframe, ends before an open-GOP one: body + tail.
    Case(hevc, 2_000_000, 5_960_000, SmartCutPlan.Mode.hybridSmartCut, 100),
    // Whole GOPs with B-frames: a single stream copy.
    Case(h264, 2_000_000, 5_960_000, SmartCutPlan.Mode.streamCopy, 100),
  ];
  foreach (i, ref c; cases) {
    const string outPath = buildPath(dir, "out" ~ to!string(i) ~ ".mp4");
    const mode = exportWithFfmpeg(c.input, outPath, c.inUs, c.outUs);
    if (mode.isNull) {
      return; // no ffmpeg CLI
    }
    assert(mode.get() == c.mode);
    const long frames = countVideoFrames(outPath);
    assert(frames == c.frames, c.input ~ " [" ~ to!string(c.inUs) ~ ", "
      ~ to!string(c.outUs) ~ "]: " ~ to!string(frames) ~ " frames, expected "
      ~ to!string(c.frames));
    const string errors = decodeErrors(outPath);
    assert(errors.length == 0, errors);
  }
}
