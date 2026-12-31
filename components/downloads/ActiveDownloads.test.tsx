import { act, render, screen } from "@testing-library/react-native";
import type { JobStatus } from "@/providers/Downloads/types";
import ActiveDownloads from "./ActiveDownloads";

let mockProcesses: JobStatus[];
jest.mock("@/providers/DownloadProvider", () => ({
  useDownload: () => ({ processes: mockProcesses }),
}));
jest.mock("@/hooks/useAppRouter", () => ({
  __esModule: true,
  default: jest.fn(),
}));
jest.mock("@/hooks/useNetworkAwareQueryClient", () => ({
  useNetworkAwareQueryClient: jest.fn(),
}));
jest.mock("@/utils/mmkv", () => ({ storage: { getString: jest.fn() } }));
jest.mock("sonner-native", () => ({ toast: { error: jest.fn() } }));
jest.mock("@expo/vector-icons", () => ({ Ionicons: () => null }));
jest.mock("expo-image", () => ({ Image: () => null }));
jest.mock("react-i18next", () => ({
  useTranslation: () => ({
    t: (
      key: string,
      values?: { active?: number; queued?: number; speed?: string },
    ) => {
      if (key === "home.downloads.transfer_summary") {
        return `${values?.active} downloading, ${values?.queued} queued`;
      }
      if (key === "home.downloads.total_transfer_rate") {
        return `Total: ${values?.speed}`;
      }
      return key.split(".").at(-1);
    },
  }),
}));

const now = new Date("2026-11-24T01:00:00Z");

function transfer(
  id: string,
  status: JobStatus["status"],
  speed = 1e6,
  age = 0,
): JobStatus {
  return {
    id,
    itemId: id,
    item: { Id: id, Name: id },
    inputUrl: "",
    deviceId: "",
    progress: 32,
    status,
    timestamp: now,
    mediaSource: {},
    maxBitrate: { value: 0 } as JobStatus["maxBitrate"],
    speed,
    lastProgressUpdateTime: new Date(now.getTime() - age),
  };
}

beforeEach(() => {
  jest.useFakeTimers({ now });
});

afterEach(() => {
  jest.useRealTimers();
});

test("keeps queued rows distinct and counts only fresh active rates", async () => {
  mockProcesses = [
    transfer("Active A", "downloading", 1e6, 4000),
    transfer("Active B", "downloading", 2e6),
    transfer("Waiting", "queued", 7e6),
    transfer("Preparing", "pending", 7e6),
    transfer("Done", "completed", 7e6),
    transfer("Invalid rate", "downloading", Number.NaN),
  ];
  await render(<ActiveDownloads />);

  expect(screen.getByText("3 downloading, 2 queued")).toBeTruthy();
  expect(screen.getAllByText("queued")).toHaveLength(2);
  expect(screen.getByText("completed")).toBeTruthy();
  expect(screen.getAllByText("32%")).toHaveLength(3);
  expect(screen.getByText("Total: 3.0 MB/s")).toBeTruthy();
  expect(screen.queryByText("7.0 MB/s")).toBeNull();

  await act(async () => jest.advanceTimersByTime(1000));
  expect(screen.queryByText("1.0 MB/s")).toBeNull();
  expect(screen.getByText("Total: 2.0 MB/s")).toBeTruthy();

  await act(async () => jest.advanceTimersByTime(4000));
  expect(screen.queryByText("2.0 MB/s")).toBeNull();
  expect(screen.queryByText("Total: 2.0 MB/s")).toBeNull();
  expect(screen.getByText("3 downloading, 2 queued")).toBeTruthy();
});

test("supersedes an expiring speed on a new progress update", async () => {
  mockProcesses = [transfer("Active", "downloading", 1e6, 4000)];
  const view = await render(<ActiveDownloads />);
  await act(async () => jest.advanceTimersByTime(500));
  mockProcesses = [
    {
      ...transfer("Active", "downloading", 3500),
      lastProgressUpdateTime: new Date(Date.now()),
    },
  ];
  await view.rerender(<ActiveDownloads />);
  await act(async () => jest.advanceTimersByTime(500));

  expect(screen.queryByText("Total: 1.0 MB/s")).toBeNull();
  expect(screen.getByText("Total: 3.5 KB/s")).toBeTruthy();

  await act(async () => jest.advanceTimersByTime(4500));
  expect(screen.queryByText("Total: 3.5 KB/s")).toBeNull();
});
