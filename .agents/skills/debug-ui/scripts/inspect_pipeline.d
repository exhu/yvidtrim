#!/usr/bin/env rdmd
/**
 * Pipeline inspector for yguilib, yvidtrim, and guidemo WidgetSystems.
 * Extracts SystemPhase memberships, execution priorities, capture priorities,
 * and context reads (ctx.visibleWidgets, ctx.unclippedWidgets,
 * ctx.getPreLayoutWidgets, ctx.root) directly from D source files so phase
 * ordering stays up to date.
 */
module inspect_pipeline;

import std.conv : to;
import std.file : dirEntries, exists, isDir, isFile, readText, SpanMode;
import std.getopt : defaultGetoptPrinter, getopt, GetoptResult;
import std.path : extension;
import std.stdio : stderr, writeln, writefln;
import std.string : indexOf, splitLines, strip;

public:

enum string[] allPhases = [
  "capture",
  "event",
  "update",
  "preLayout",
  "layout",
  "postLayout",
  "render",
];

struct SystemInfo {
  string name;
  string filePath;
  size_t line;
  string[] phases;
  int priority;
  string priorityExpr;
  int capturePriority;
  string capturePriorityExpr;
  string[][string] phaseReads;
}

struct InspectOptions {
  string phaseFilter;
  bool flatSystems;
  bool showJson;
  bool includeTests;
}

int main(string[] args) {
  InspectOptions opt;
  GetoptResult res;
  try {
    res = getopt(
      args,
      "p|phase", "Show only one phase (capture|event|update|preLayout|"
        ~ "layout|postLayout|render)", &opt.phaseFilter,
      "s|systems", "List all WidgetSystems in a flat table",
      &opt.flatSystems,
      "j|json", "Output structured JSON", &opt.showJson,
      "t|include-tests", "Include systems declared inside unittest blocks",
      &opt.includeTests
    );
  } catch (Exception e) {
    stderr.writefln("Error: %s", e.msg);
    return 2;
  }

  if (res.helpWanted) {
    defaultGetoptPrinter(
      "Usage: rdmd inspect_pipeline.d [options] [paths...]",
      res.options
    );
    return 0;
  }

  if (opt.phaseFilter.length > 0 && !isValidPhase(opt.phaseFilter)) {
    stderr.writefln("Error: unknown phase '%s'", opt.phaseFilter);
    return 2;
  }

  string[] roots = args.length > 1
    ? args[1 .. $]
    : ["yguilib/source", "source"];

  foreach (r; roots) {
    if (!exists(r)) {
      stderr.writefln("Error: path does not exist: %s", r);
      return 2;
    }
  }

  int[string] priorityConsts = loadPriorityConstants(
    "yguilib/source/yguilib/widgets/system.d"
  );
  string[] files = collectSourceFiles(roots);
  SystemInfo[] systems;
  foreach (f; files) {
    systems ~= scanFileForSystems(f, priorityConsts, opt.includeTests);
  }

  if (opt.showJson) {
    printJson(systems, opt.phaseFilter);
  } else if (opt.flatSystems) {
    printFlatTable(systems);
  } else {
    printByPhase(systems, opt.phaseFilter);
  }
  return 0;
}

private:

bool isValidPhase(string p) {
  foreach (cand; allPhases) {
    if (cand == p) {
      return true;
    }
  }
  return false;
}

string[] collectSourceFiles(const(string)[] roots) {
  import std.algorithm.sorting : sort;

  string[] files;
  foreach (r; roots) {
    if (isFile(r)) {
      if (extension(r) == ".d") {
        files ~= r;
      }
      continue;
    }
    if (!isDir(r)) {
      continue;
    }
    foreach (entry; dirEntries(r, SpanMode.depth)) {
      if (entry.isFile && extension(entry.name) == ".d") {
        files ~= entry.name;
      }
    }
  }
  sort(files);
  return files;
}

int[string] loadPriorityConstants(string systemFile) {
  int[string] map;
  map["defaultPriority"] = 0;
  if (!exists(systemFile) || !isFile(systemFile)) {
    return map;
  }
  parsePriorityEnums(readText(systemFile), map);
  return map;
}

void parsePriorityEnums(string content, ref int[string] map) {
  import std.regex : ctRegex, matchAll;

  enum pat = ctRegex!(
    `enum\s+int\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(-?[0-9]+)\s*;`
  );
  foreach (m; matchAll(content, pat)) {
    try {
      map[m[1]] = to!int(m[2]);
    } catch (Exception) {
    }
  }
}

SystemInfo[] scanFileForSystems(
  string path,
  const ref int[string] globalConsts,
  bool includeTests
) {
  import std.regex : ctRegex, matchFirst;

  const string text = readText(path);
  const string[] lines = text.splitLines();
  const size_t firstUnittest = findFirstUnittestLine(lines);

  int[string] localConsts;
  foreach (k, v; globalConsts) {
    localConsts[k] = v;
  }
  parsePriorityEnums(text, localConsts);

  enum classPat = ctRegex!(
    `^\s*(?:(?:final|abstract|static)\s+)*class\s+`
    ~ `([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(?:TwoPass)?WidgetSystem\b`
  );

  SystemInfo[] found;
  for (size_t i = 0; i < lines.length; ++i) {
    if (!includeTests && firstUnittest != size_t.max && i >= firstUnittest) {
      break;
    }
    auto m = matchFirst(lines[i], classPat);
    if (m.empty) {
      continue;
    }
    const size_t endLine = findMatchingBraceLine(lines, i);
    const string classBody = joinRange(lines, i, endLine);
    found ~= extractSystemInfo(
      m[1], path, i + 1, classBody, localConsts
    );
  }
  return found;
}

size_t findFirstUnittestLine(const(string)[] lines) {
  import std.regex : ctRegex, matchFirst;

  enum utPat = ctRegex!(`^\s*(?:version\s*\(\s*unittest\s*\)|unittest\b)`);
  foreach (i, line; lines) {
    if (!matchFirst(line, utPat).empty) {
      return i;
    }
  }
  return size_t.max;
}

size_t findMatchingBraceLine(const(string)[] lines, size_t startLine) {
  int depth = 0;
  bool seenOpen = false;
  for (size_t i = startLine; i < lines.length; ++i) {
    foreach (char c; lines[i]) {
      if (c == '{') {
        depth++;
        seenOpen = true;
      } else if (c == '}') {
        depth--;
        if (seenOpen && depth <= 0) {
          return i;
        }
      }
    }
  }
  return lines.length > 0 ? lines.length - 1 : 0;
}

string joinRange(const(string)[] lines, size_t from, size_t toIdx) {
  import std.array : Appender;

  Appender!string buf;
  const size_t lim = toIdx < lines.length ? toIdx : lines.length - 1;
  for (size_t i = from; i <= lim; ++i) {
    buf.put(lines[i]);
    buf.put('\n');
  }
  return buf.data;
}

SystemInfo extractSystemInfo(
  string name,
  string path,
  size_t line,
  string classBody,
  const ref int[string] consts
) {
  SystemInfo info;
  info.name = name;
  info.filePath = path;
  info.line = line;
  info.phases = extractPhases(classBody);

  const string prioExpr = extractReturnExpr(classBody, "getPriority");
  info.priorityExpr = prioExpr.length > 0 ? prioExpr : "defaultPriority";
  info.priority = evalPriorityExpr(info.priorityExpr, consts);

  const string capExpr = extractReturnExpr(classBody, "getCapturePriority");
  if (capExpr.length > 0) {
    info.capturePriorityExpr = capExpr;
    info.capturePriority = evalPriorityExpr(capExpr, consts);
  } else {
    info.capturePriorityExpr = info.priorityExpr;
    info.capturePriority = info.priority;
  }

  foreach (p; info.phases) {
    const string methodName = phaseMethodName(p);
    const string methodBody = extractMethodBody(classBody, methodName);
    info.phaseReads[p] = detectContextReads(methodBody, classBody);
  }
  return info;
}

string[] extractPhases(string classBody) {
  import std.regex : ctRegex, matchAll;

  const string bodyText = extractMethodBody(classBody, "getPhases");
  if (bodyText.length == 0) {
    return null;
  }
  enum phasePat = ctRegex!(`SystemPhase\.([A-Za-z_][A-Za-z0-9_]*)`);
  string[] phases;
  foreach (m; matchAll(bodyText, phasePat)) {
    const string p = m[1];
    if (p == "none") {
      continue;
    }
    if (!containsStr(phases, p)) {
      phases ~= p;
    }
  }
  return phases;
}

string extractReturnExpr(string classBody, string methodName) {
  import std.regex : ctRegex, matchFirst;

  const string methodBody = extractMethodBody(classBody, methodName);
  if (methodBody.length == 0) {
    return "";
  }
  enum retPat = ctRegex!(`return\s+([^;]+);`);
  auto m = matchFirst(methodBody, retPat);
  return m.empty ? "" : strip(m[1]);
}

int evalPriorityExpr(string expr, const ref int[string] consts) {
  string clean = strip(expr);
  if (clean.length == 0) {
    return 0;
  }
  const ptrdiff_t dot = clean.indexOf('.');
  if (dot >= 0 && dot + 1 < clean.length) {
    clean = clean[dot + 1 .. $];
  }
  if (auto p = clean in consts) {
    return *p;
  }
  try {
    return to!int(clean);
  } catch (Exception) {
    return 0;
  }
}

string phaseMethodName(string phase) {
  switch (phase) {
    case "capture": return "handleCaptureEvent";
    case "event": return "handleEvent";
    default: return phase;
  }
}

string extractMethodBody(string classBody, string methodName) {
  const string[] lines = classBody.splitLines();
  const string needle = methodName ~ "(";
  for (size_t i = 0; i < lines.length; ++i) {
    const string ln = lines[i];
    if (ln.indexOf("override") < 0 || ln.indexOf(needle) < 0) {
      continue;
    }
    const size_t endLine = findMatchingBraceLine(lines, i);
    return joinRange(lines, i, endLine);
  }
  return "";
}

string[] detectContextReads(string methodBody, string classBody) {
  string[] reads;
  collectCtxTokens(methodBody, reads);
  // Also follow one level of private helper calls that pass `ctx`.
  import std.regex : ctRegex, matchAll;

  enum callPat = ctRegex!(`\b([a-z_][A-Za-z0-9_]*)\s*\([^)]*\bctx\b`);
  foreach (m; matchAll(methodBody, callPat)) {
    const string fn = m[1];
    const string helperBody = extractAnyMethodBody(classBody, fn);
    if (helperBody.length > 0) {
      collectCtxTokens(helperBody, reads);
    }
  }
  return reads;
}

string extractAnyMethodBody(string classBody, string fnName) {
  const string[] lines = classBody.splitLines();
  const string needle = " " ~ fnName ~ "(";
  for (size_t i = 0; i < lines.length; ++i) {
    const string ln = lines[i];
    if (ln.indexOf(needle) < 0 || ln.indexOf(";") >= 0) {
      continue;
    }
    const size_t endLine = findMatchingBraceLine(lines, i);
    return joinRange(lines, i, endLine);
  }
  return "";
}

void collectCtxTokens(string code, ref string[] reads) {
  static immutable string[] tokens = [
    "ctx.visibleWidgets",
    "ctx.unclippedWidgets",
    "ctx.getPreLayoutWidgets",
    "ctx.root",
  ];
  foreach (tok; tokens) {
    if (code.indexOf(tok) >= 0 && !containsStr(reads, tok)) {
      reads ~= tok;
    }
  }
}

bool containsStr(const(string)[] arr, string val) {
  foreach (s; arr) {
    if (s == val) {
      return true;
    }
  }
  return false;
}

void printByPhase(SystemInfo[] systems, string phaseFilter) {
  import std.algorithm.sorting : sort;
  import std.array : join;

  const string[] phases = phaseFilter.length > 0 ? [phaseFilter] : allPhases;
  foreach (phase; phases) {
    SystemInfo[] matched;
    foreach (s; systems) {
      if (containsStr(s.phases, phase)) {
        matched ~= s;
      }
    }
    const bool isCap = (phase == "capture");
    sort!((a, b) {
      const int pa = isCap ? a.capturePriority : a.priority;
      const int pb = isCap ? b.capturePriority : b.priority;
      if (pa != pb) {
        return pa < pb;
      }
      return a.name < b.name;
    })(matched);

    writefln("=== Phase: %s (%d) ===", phase, matched.length);
    foreach (s; matched) {
      const int prio = isCap ? s.capturePriority : s.priority;
      const string[]* rp = phase in s.phaseReads;
      const string readsStr = (rp !is null && (*rp).length > 0)
        ? (*rp).join(", ")
        : "-";
      writefln(
        "  [%4d] %-26s reads: %-34s (%s:%d)",
        prio, s.name, readsStr, s.filePath, s.line
      );
    }
    writeln();
  }
}

void printFlatTable(SystemInfo[] systems) {
  import std.algorithm.sorting : sort;
  import std.array : join;

  SystemInfo[] sorted = systems.dup;
  sort!((a, b) => a.name < b.name)(sorted);

  writefln("=== WidgetSystems (%d) ===", sorted.length);
  foreach (s; sorted) {
    writefln(
      "  %-26s prio=%-4d cap=%-4d phases=[%s] (%s:%d)",
      s.name, s.priority, s.capturePriority,
      s.phases.join(", "), s.filePath, s.line
    );
  }
}

void printJson(const(SystemInfo)[] systems, string phaseFilter) {
  import std.json : JSONValue;

  JSONValue[] arr;
  foreach (s; systems) {
    if (phaseFilter.length > 0 && !containsStr(s.phases, phaseFilter)) {
      continue;
    }
    JSONValue[string] obj;
    obj["name"] = JSONValue(s.name);
    obj["file"] = JSONValue(s.filePath);
    obj["line"] = JSONValue(s.line);
    obj["priority"] = JSONValue(s.priority);
    obj["capturePriority"] = JSONValue(s.capturePriority);

    JSONValue[] ph;
    foreach (p; s.phases) {
      ph ~= JSONValue(p);
    }
    obj["phases"] = JSONValue(ph);

    JSONValue[string] readsObj;
    foreach (p, list; s.phaseReads) {
      JSONValue[] rArr;
      foreach (tok; list) {
        rArr ~= JSONValue(tok);
      }
      readsObj[p] = JSONValue(rArr);
    }
    obj["phaseReads"] = JSONValue(readsObj);
    arr ~= JSONValue(obj);
  }
  writeln(JSONValue(arr).toPrettyString());
}
