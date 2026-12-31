import type { JobStatus } from "@/providers/Downloads/types";

// Native reports progress about twice a second while bytes are arriving.
// After a pause, do not keep displaying the previous transfer rate.
const RATE_MAX_AGE_MS = 5_000;

type Transfer = Pick<JobStatus, "status" | "speed" | "lastProgressUpdateTime">;

export function getFreshTransferRate(transfer: Transfer, now: number) {
  const { status, speed, lastProgressUpdateTime } = transfer;
  if (
    status !== "downloading" ||
    speed === undefined ||
    !Number.isFinite(speed) ||
    speed <= 0
  )
    return null;

  const measuredAt = lastProgressUpdateTime?.getTime();
  if (
    measuredAt === undefined ||
    !Number.isFinite(measuredAt) ||
    measuredAt > now ||
    now - measuredAt >= RATE_MAX_AGE_MS
  )
    return null;

  return { speed, expiresAt: measuredAt + RATE_MAX_AGE_MS };
}

export function getTransferOverview(
  transfers: readonly Transfer[],
  now: number,
) {
  let active = 0;
  let queued = 0;
  let combinedRate = 0;
  let nextExpiration: number | undefined;

  for (const transfer of transfers) {
    if (transfer.status === "queued" || transfer.status === "pending") {
      queued += 1;
      continue;
    }
    if (transfer.status !== "downloading") continue;

    active += 1;
    const rate = getFreshTransferRate(transfer, now);
    if (!rate) continue;

    combinedRate += rate.speed;
    nextExpiration = Math.min(nextExpiration ?? Infinity, rate.expiresAt);
  }

  return { active, queued, combinedRate, nextExpiration };
}
