import { isCanonicalCid } from './urls.mjs';

// History.entries is the canonical ascending success list from the chain reader.
export function selectVersion(history, selectedRound = null) {
  const entries = history.entries;
  const count = entries.length;
  const index = selectedRound === null
    ? count - 1
    : entries.findIndex(({ round }) => round === selectedRound);
  const entry = entries[index];
  if (!entry) {
    return {
      round: selectedRound, ordinal: null, count,
      label: selectedRound === null ? 'no version yet' : 'selected version unavailable',
      previousRound: null, nextRound: null, selection: null,
      reason: selectedRound === null ? 'No successful version yet.' : 'The selected round is absent from current history.',
    };
  }

  const ordinal = index + 1;
  const selection = isCanonicalCid(entry.cid)
    ? { kind: 'saved', round: entry.round, cid: entry.cid }
    : null;
  return {
    round: entry.round, ordinal, count, label: `version ${ordinal} of ${count}`,
    previousRound: entries[index - 1]?.round ?? null,
    nextRound: entries[index + 1]?.round ?? null,
    selection,
    reason: selection ? null : 'Historical snapshot unavailable for this round.',
  };
}
