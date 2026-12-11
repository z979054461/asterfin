import { useEffect, useReducer } from "react";
import { useTranslation } from "react-i18next";
import { View, type ViewProps } from "react-native";
import { Text } from "@/components/common/Text";
import { useDownload } from "@/providers/DownloadProvider";
import { formatNetworkSpeed } from "@/utils/networkSpeed";
import { DownloadCard } from "./DownloadCard";
import { getTransferOverview } from "./transferOverview";

interface ActiveDownloadsProps extends ViewProps {}

export default function ActiveDownloads({ ...props }: ActiveDownloadsProps) {
  const { t } = useTranslation();
  const { processes } = useDownload();
  const [, refresh] = useReducer((n: number) => n + 1, 0);

  // Filter out any invalid processes before rendering
  const validProcesses = processes?.filter((p) => p?.item?.Id) || [];

  const now = Date.now();
  const { active, queued, combinedRate, nextExpiration } = getTransferOverview(
    validProcesses,
    now,
  );
  useEffect(() => {
    if (nextExpiration === undefined) return;
    const timer = setTimeout(refresh, Math.max(0, nextExpiration - Date.now()));
    return () => clearTimeout(timer);
  }, [nextExpiration]);

  if (validProcesses.length === 0)
    return (
      <View {...props} className='bg-neutral-900 p-4 rounded-2xl'>
        <Text className='text-lg font-bold'>
          {t("home.downloads.active_download")}
        </Text>
        <Text className='opacity-50'>
          {t("home.downloads.no_active_downloads")}
        </Text>
      </View>
    );

  return (
    <View {...props} className='bg-neutral-900 p-4 rounded-2xl'>
      <Text className='text-lg font-bold'>
        {t("home.downloads.active_downloads")}
      </Text>
      {(active > 0 || queued > 0) && (
        <View className='mb-2 flex-row flex-wrap items-baseline gap-x-3'>
          <Text className='text-xs text-neutral-300'>
            {t("home.downloads.transfer_summary", { active, queued })}
          </Text>
          {combinedRate > 0 && (
            <Text className='text-xs text-purple-400'>
              {t("home.downloads.total_transfer_rate", {
                speed: formatNetworkSpeed(combinedRate),
              })}
            </Text>
          )}
        </View>
      )}
      <View className='mt-1 gap-y-2'>
        {validProcesses.map((p) => (
          <DownloadCard key={p.id} process={p} now={now} />
        ))}
      </View>
    </View>
  );
}
