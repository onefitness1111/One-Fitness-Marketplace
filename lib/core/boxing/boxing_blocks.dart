import "../../data/models/boxing_program.dart";

/// How far a time stepper moves. 2:30 becomes 2:15.
const boxingTimeStepSeconds = 15;

/// Shortest round the stepper will set. A saved round that is already
/// shorter stays until the coach taps plus, which brings it up to this.
const boxingMinRoundSeconds = 15;

/// Rest can be zero. That is no rest after the rounds in the block.
const boxingMinRestSeconds = 0;

/// Plus stops here. Long enough for a slow technical round.
const boxingMaxClockSeconds = 30 * 60;

int boxingBlockTotal(List<BoxingBlock> blocks) =>
    blocks.fold(0, (sum, block) => sum + block.rounds);

/// "Rounds 1-3", or "Round 4" when the block is a single round.
String boxingBlockRangeLabel(List<BoxingBlock> blocks, int index) {
  if (index < 0 || index >= blocks.length) return "";
  var start = 1;
  for (var i = 0; i < index; i++) {
    start += blocks[i].rounds;
  }
  final count = blocks[index].rounds;
  final end = start + count - 1;
  if (count <= 1) return "Round $start";
  return "Rounds $start-$end";
}

/// One line under a day title. A single block keeps the old wording.
String boxingDayClockLine(BoxingProgram program) {
  final list = program.effectiveBlocks;
  if (list.length <= 1) {
    final block = list.first;
    return "Round ${formatBoxingClock(block.roundSeconds)} · Break ${formatBoxingClock(block.breakSeconds)}";
  }
  return [
    for (var i = 0; i < list.length; i++)
      "${boxingBlockRangeLabel(list, i)} ${formatBoxingClock(list[i].roundSeconds)} / ${formatBoxingClock(list[i].breakSeconds)}",
  ].join(" · ");
}

/// The line on a saved template. One block keeps the old wording.
String boxingTemplateLine(BoxingProgram program) {
  final list = program.effectiveBlocks;
  if (list.length <= 1) {
    return "${program.totalRounds} rounds · ${formatBoxingClock(program.roundSeconds)} · break ${formatBoxingClock(program.breakSeconds)}";
  }
  return "${program.totalRounds} rounds · ${list.length} blocks";
}

/// Step [current] by [steps] chunks of 15 seconds.
///
/// A length that is not on the 15 second grid steps from where it is.
/// Stepping down past the minimum lands on the minimum. Stepping up from
/// below the minimum lands on the minimum.
int stepBoxingSeconds(
  int current,
  int steps, {
  required int minSeconds,
  required int maxSeconds,
}) {
  if (steps == 0) return current;
  if (steps < 0) {
    if (current <= minSeconds) return current;
    final next = current + steps * boxingTimeStepSeconds;
    return next < minSeconds ? minSeconds : next;
  }
  if (current >= maxSeconds) return current;
  if (current < minSeconds) return minSeconds;
  final next = current + steps * boxingTimeStepSeconds;
  return next > maxSeconds ? maxSeconds : next;
}

/// Plus adds a round to the last block. Minus takes one off the last block.
/// A last block that would drop to zero is removed, unless it is the only
/// block. The total never goes below 1.
List<BoxingBlock> changeBoxingTotal(List<BoxingBlock> blocks, int delta) {
  if (delta == 0 || blocks.isEmpty) return blocks;
  var list = blocks;
  if (delta > 0) {
    for (var step = 0; step < delta; step++) {
      final last = list.last;
      list = [...list.sublist(0, list.length - 1), last.copyWith(rounds: last.rounds + 1)];
    }
    return list;
  }
  for (var step = 0; step < -delta; step++) {
    if (boxingBlockTotal(list) <= 1) return list;
    final last = list.last;
    if (last.rounds > 1) {
      list = [...list.sublist(0, list.length - 1), last.copyWith(rounds: last.rounds - 1)];
    } else if (list.length > 1) {
      list = list.sublist(0, list.length - 1);
    } else {
      return list;
    }
  }
  return list;
}

/// Plus or minus on one block's round count. The total is the new sum.
/// A block stays at least 1 round. Removing a block is separate.
List<BoxingBlock> changeBlockRounds(List<BoxingBlock> blocks, int index, int delta) {
  if (index < 0 || index >= blocks.length || delta == 0) return blocks;
  final next = blocks[index].rounds + delta;
  if (next < 1) return blocks;
  return [
    for (var i = 0; i < blocks.length; i++)
      if (i == index) blocks[i].copyWith(rounds: next) else blocks[i],
  ];
}

List<BoxingBlock> changeBlockRoundLength(List<BoxingBlock> blocks, int index, int steps) =>
    _changeTime(blocks, index, steps, work: true);

List<BoxingBlock> changeBlockRest(List<BoxingBlock> blocks, int index, int steps) =>
    _changeTime(blocks, index, steps, work: false);

/// The stepper on a template block whose length is still blank.
///
/// Plus and minus both land on the shortest round and clear the blank.
/// A block that already has a length uses [changeBlockRoundLength].
List<BoxingBlock> commitBlockRoundLength(List<BoxingBlock> blocks, int index, int steps) {
  if (index < 0 || index >= blocks.length) return blocks;
  final block = blocks[index];
  if (!block.workUnset) return changeBlockRoundLength(blocks, index, steps);
  return [
    for (var i = 0; i < blocks.length; i++)
      if (i == index)
        block.copyWith(roundSeconds: boxingMinRoundSeconds, workUnset: false)
      else
        blocks[i],
  ];
}

/// Plus on a blank rest becomes 0:15. Minus becomes 0:00, which is no rest.
/// A block that already has a rest uses [changeBlockRest].
List<BoxingBlock> commitBlockRest(List<BoxingBlock> blocks, int index, int steps) {
  if (index < 0 || index >= blocks.length) return blocks;
  final block = blocks[index];
  if (!block.restUnset) return changeBlockRest(blocks, index, steps);
  final seconds = steps < 0 ? boxingMinRestSeconds : boxingTimeStepSeconds;
  return [
    for (var i = 0; i < blocks.length; i++)
      if (i == index) block.copyWith(breakSeconds: seconds, restUnset: false) else blocks[i],
  ];
}

List<BoxingBlock> _changeTime(List<BoxingBlock> blocks, int index, int steps, {required bool work}) {
  if (index < 0 || index >= blocks.length || steps == 0) return blocks;
  final block = blocks[index];
  final current = work ? block.roundSeconds : block.breakSeconds;
  final next = stepBoxingSeconds(
    current,
    steps,
    minSeconds: work ? boxingMinRoundSeconds : boxingMinRestSeconds,
    maxSeconds: boxingMaxClockSeconds,
  );
  if (next == current) return blocks;
  final updated = work ? block.copyWith(roundSeconds: next) : block.copyWith(breakSeconds: next);
  return [
    for (var i = 0; i < blocks.length; i++)
      if (i == index) updated else blocks[i],
  ];
}

/// A new block starts at one round and copies the previous lengths.
/// The total grows by that one round.
List<BoxingBlock> addBoxingBlock(List<BoxingBlock> blocks) {
  if (blocks.isEmpty) {
    return const [BoxingBlock(rounds: 1, roundSeconds: 180, breakSeconds: 60)];
  }
  final last = blocks.last;
  return [
    ...blocks,
    BoxingBlock(rounds: 1, roundSeconds: last.roundSeconds, breakSeconds: last.breakSeconds),
  ];
}

/// The coach's name for one block. Blank clears it.
List<BoxingBlock> renameBoxingBlock(List<BoxingBlock> blocks, int index, String name) {
  if (index < 0 || index >= blocks.length) return blocks;
  final next = blocks[index].copyWith(drillName: name, keepName: false);
  if (next.drillName == blocks[index].drillName) return blocks;
  return [
    for (var i = 0; i < blocks.length; i++)
      if (i == index) next else blocks[i],
  ];
}

/// Every block except the first can be removed. Its rounds leave the total.
List<BoxingBlock> removeBoxingBlock(List<BoxingBlock> blocks, int index) {
  if (index <= 0 || index >= blocks.length) return blocks;
  return [...blocks.sublist(0, index), ...blocks.sublist(index + 1)];
}
