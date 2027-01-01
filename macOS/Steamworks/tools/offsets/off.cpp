#include <stdio.h>
#include <stddef.h>
#include "steam/isteamugc.h"
#include "steam/isteamremotestorage.h"

#define P(type, field) printf("  %-34s %4zu\n", #field, offsetof(type, field))


// ─────────────────────────────────────────────────────────────
// 编译期断言：把关键布局钉死。
//
// 为什么放这里而不是 Swift 测试里：这些常量在 Swift 侧只能写成字面量，
// 一旦 SDK 换版本或打包方式变化，两边会**静默脱节** ——
// 表现是读出乱码数据而不是报错。放在 C 侧可以用编译器直接守住。
//
// 若这里断言失败：说明 SDK 或打包方式变了，必须同步更新
// SteamWorkshop.swift 里的偏移常量，并重新核对 docs/steam-facts.md。
// ─────────────────────────────────────────────────────────────
static_assert(sizeof(SteamUGCQueryCompleted_t) == 280,
              "SteamUGCQueryCompleted_t 布局变了，需同步更新 Swift 侧偏移");
static_assert(offsetof(SteamUGCQueryCompleted_t, m_eResult) == 8,
              "m_eResult 偏移变了");
static_assert(offsetof(SteamUGCQueryCompleted_t, m_unNumResultsReturned) == 12,
              "结果条数偏移变了");
static_assert(sizeof(SteamUGCDetails_t) == 9772,
              "SteamUGCDetails_t 布局变了");
static_assert(offsetof(SteamUGCDetails_t, m_ulSteamIDOwner) == 8156,
              "m_ulSteamIDOwner 偏移变了");
static_assert(sizeof(RemoteStorageSubscribePublishedFileResult_t) == 12,
              "订阅结果布局变了（macOS 为 pack(4)）");
static_assert(offsetof(RemoteStorageSubscribePublishedFileResult_t, m_nPublishedFileId) == 4,
              "订阅结果里的作品 ID 偏移变了");
static_assert(RemoteStorageSubscribePublishedFileResult_t::k_iCallback == 1313,
              "订阅回调 ID 变了");
static_assert(RemoteStorageUnsubscribePublishedFileResult_t::k_iCallback == 1315,
              "取消订阅回调 ID 变了");
static_assert(DownloadItemResult_t::k_iCallback == 3406,
              "DownloadItemResult_t 回调 ID 变了（注意不是订阅结果）");
static_assert(SteamUGCQueryCompleted_t::k_iCallback == 3401,
              "查询完成回调 ID 变了");

int main(void) {
    printf("sizeof(SteamUGCDetails_t) = %zu\n", sizeof(SteamUGCDetails_t));
    printf("SteamUGCDetails_t:\n");
    P(SteamUGCDetails_t, m_nPublishedFileId);
    P(SteamUGCDetails_t, m_eResult);
    P(SteamUGCDetails_t, m_eFileType);
    P(SteamUGCDetails_t, m_nCreatorAppID);
    P(SteamUGCDetails_t, m_nConsumerAppID);
    P(SteamUGCDetails_t, m_rgchTitle);
    P(SteamUGCDetails_t, m_rgchDescription);
    P(SteamUGCDetails_t, m_ulSteamIDOwner);
    P(SteamUGCDetails_t, m_rtimeCreated);
    P(SteamUGCDetails_t, m_rtimeUpdated);
    P(SteamUGCDetails_t, m_unVotesUp);
    P(SteamUGCDetails_t, m_unVotesDown);
    P(SteamUGCDetails_t, m_flScore);
    P(SteamUGCDetails_t, m_unNumChildren);

    printf("\nsizeof(SteamUGCQueryCompleted_t) = %zu\n", sizeof(SteamUGCQueryCompleted_t));
    P(SteamUGCQueryCompleted_t, m_handle);
    P(SteamUGCQueryCompleted_t, m_eResult);
    P(SteamUGCQueryCompleted_t, m_unNumResultsReturned);
    P(SteamUGCQueryCompleted_t, m_unTotalMatchingResults);
    P(SteamUGCQueryCompleted_t, m_bCachedData);
    P(SteamUGCQueryCompleted_t, m_rgchNextCursor);

    printf("\nsizeof(SubmitItemUpdateResult_t) = %zu\n", sizeof(SubmitItemUpdateResult_t));
    P(SubmitItemUpdateResult_t, m_eResult);
    P(SubmitItemUpdateResult_t, m_bUserNeedsToAcceptWorkshopLegalAgreement);
    P(SubmitItemUpdateResult_t, m_nPublishedFileId);

    printf("\nsizeof(CreateItemResult_t) = %zu\n", sizeof(CreateItemResult_t));
    P(CreateItemResult_t, m_eResult);
    P(CreateItemResult_t, m_bUserNeedsToAcceptWorkshopLegalAgreement);
    P(CreateItemResult_t, m_nPublishedFileId);

    printf("\nsizeof(SteamUGCDetails_t) 尾部确认: %zu\n", sizeof(SteamUGCDetails_t));
    return 0;
}
