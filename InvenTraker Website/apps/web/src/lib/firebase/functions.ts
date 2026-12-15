import { httpsCallable } from "firebase/functions"
import { functions } from "@/lib/firebase/client"
import type {
  ListMyOrganizationsRequest,
  ListMyOrganizationsResponse,
  EnsurePlatformPreferenceProfileRequest,
  EnsurePlatformPreferenceProfileResponse,
  PdfToHowtoDraftRequest,
  PdfToHowtoDraftResponse,
  GetStoreRecommendationsRequest,
  GetStoreRecommendationsResponse,
  CommitOrderRecommendationsRequest,
  CommitOrderRecommendationsResponse,
  GenerateOrderSuggestionsRequest,
  GenerateOrderSuggestionsResponse,
  ComputeFinancialHealthRequest,
  ComputeFinancialHealthResponse,
  AdminSafeEditRequest,
  AdminSafeEditResponse,
  AdminListOrganizationsRequest,
  AdminListOrganizationsResponse,
  AdminOrganizationDetailRequest,
  AdminOrganizationDetailResponse,
  AdminStoreDetailRequest,
  AdminStoreDetailResponse,
  AdminAuditLogsRequest,
  AdminAuditLogsResponse,
  ClaimOrganizationByCompanyCodeRequest,
  ClaimOrganizationByCompanyCodeResponse,
  ListPublicStripePlansRequest,
  ListPublicStripePlansResponse
} from "@inventracker/shared"

export async function listMyOrganizations(
  input: ListMyOrganizationsRequest = {}
): Promise<ListMyOrganizationsResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<ListMyOrganizationsRequest, ListMyOrganizationsResponse>(
    functions,
    "listMyOrganizations"
  )
  const result = await callable(input)
  return result.data
}

export async function ensureProfile(input: EnsurePlatformPreferenceProfileRequest): Promise<EnsurePlatformPreferenceProfileResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<EnsurePlatformPreferenceProfileRequest, EnsurePlatformPreferenceProfileResponse>(
    functions,
    "ensurePlatformPreferenceProfile"
  )
  const result = await callable(input)
  return result.data
}

export async function parsePdfToHowto(input: PdfToHowtoDraftRequest): Promise<PdfToHowtoDraftResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<PdfToHowtoDraftRequest, PdfToHowtoDraftResponse>(functions, "pdfToHowtoDraft")
  const result = await callable(input)
  return result.data
}

export async function generateSuggestions(input: GenerateOrderSuggestionsRequest): Promise<GenerateOrderSuggestionsResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<GenerateOrderSuggestionsRequest, GenerateOrderSuggestionsResponse>(functions, "generateOrderSuggestions")
  const result = await callable(input)
  return result.data
}

export async function getStoreRecommendations(
  input: GetStoreRecommendationsRequest
): Promise<GetStoreRecommendationsResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<GetStoreRecommendationsRequest, GetStoreRecommendationsResponse>(
    functions,
    "getStoreRecommendations"
  )
  const result = await callable(input)
  return result.data
}

export async function commitOrderRecommendations(
  input: CommitOrderRecommendationsRequest
): Promise<CommitOrderRecommendationsResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<CommitOrderRecommendationsRequest, CommitOrderRecommendationsResponse>(
    functions,
    "commitOrderRecommendations"
  )
  const result = await callable(input)
  return result.data
}

export async function computeFinancialHealth(input: ComputeFinancialHealthRequest): Promise<ComputeFinancialHealthResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<ComputeFinancialHealthRequest, ComputeFinancialHealthResponse>(functions, "computeFinancialHealth")
  const result = await callable(input)
  return result.data
}

export async function saveOrganizationWebsiteConfigByCallable<TConfig extends Record<string, unknown>>(input: {
  orgId: string
  config: TConfig
  mode: "draft" | "publish" | "unpublish"
}): Promise<(TConfig & { id: string; updatedAt?: unknown; updatedBy?: string }) | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId: string; config: TConfig; mode: "draft" | "publish" | "unpublish" },
    TConfig & { id: string; updatedAt?: unknown; updatedBy?: string }
  >(functions, "saveOrganizationWebsiteConfig")
  const result = await callable(input)
  return result.data
}

export async function adminSafeEdit(input: AdminSafeEditRequest): Promise<AdminSafeEditResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<AdminSafeEditRequest, AdminSafeEditResponse>(functions, "adminSafeEdit")
  const result = await callable(input)
  return result.data
}

export async function adminListOrganizations(input: AdminListOrganizationsRequest): Promise<AdminListOrganizationsResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<AdminListOrganizationsRequest, AdminListOrganizationsResponse>(
    functions,
    "adminListOrganizations"
  )
  const result = await callable(input)
  return result.data
}

export async function adminGetOrganizationDetail(
  input: AdminOrganizationDetailRequest
): Promise<AdminOrganizationDetailResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<AdminOrganizationDetailRequest, AdminOrganizationDetailResponse>(
    functions,
    "adminGetOrganizationDetail"
  )
  const result = await callable(input)
  return result.data
}

export async function adminGetStoreDetail(input: AdminStoreDetailRequest): Promise<AdminStoreDetailResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<AdminStoreDetailRequest, AdminStoreDetailResponse>(functions, "adminGetStoreDetail")
  const result = await callable(input)
  return result.data
}

export async function adminListAuditLogs(input: AdminAuditLogsRequest): Promise<AdminAuditLogsResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<AdminAuditLogsRequest, AdminAuditLogsResponse>(functions, "adminListAuditLogs")
  const result = await callable(input)
  return result.data
}

export async function claimOrganizationByCompanyCode(
  input: ClaimOrganizationByCompanyCodeRequest
): Promise<ClaimOrganizationByCompanyCodeResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<
    ClaimOrganizationByCompanyCodeRequest,
    ClaimOrganizationByCompanyCodeResponse
  >(functions, "claimOrganizationByCompanyCode")
  const result = await callable(input)
  return result.data
}

export type SendOrgNotificationRequest = {
  orgId: string
  storeId?: string
  name: string
  content: string
  attachmentAssetId?: string
  attachmentName?: string
  attachmentUrl?: string
  attachmentContentType?: string
  attachmentSizeBytes?: number
  roleTargets: string[]
  dispatchMode: "immediate" | "scheduled"
  scheduledFor?: Date | string
  senderName?: string
  senderEmployeeId?: string
}

export type SendOrgNotificationResponse = {
  ok: boolean
  id: string
  pushSummary?: {
    recipientUsers: number
    recipientDevices: number
    sent: number
    failed: number
  } | null
  pushError?: string | null
}

export async function sendOrgNotification(input: SendOrgNotificationRequest): Promise<SendOrgNotificationResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<SendOrgNotificationRequest, SendOrgNotificationResponse>(
    functions,
    "sendOrgNotification"
  )
  const result = await callable(input)
  return result.data
}

export async function removeOrgNotificationByCallable(input: {
  orgId: string
  notificationId: string
}): Promise<{ ok: boolean } | null> {
  if (!functions) return null
  const callable = httpsCallable<{ orgId: string; notificationId: string }, { ok: boolean }>(
    functions,
    "removeOrgNotification"
  )
  const result = await callable(input)
  return result.data
}

export async function sendPlatformNotification(input: {
  orgId?: string
  name: string
  content: string
  includeEmployees?: boolean
}): Promise<{ ok: boolean; organizationsNotified: number; pushSent: number; pushFailed: number } | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId?: string; name: string; content: string; includeEmployees?: boolean },
    { ok: boolean; organizationsNotified: number; pushSent: number; pushFailed: number }
  >(functions, "sendPlatformNotification")
  const result = await callable(input)
  return result.data
}

export async function requestStoreAccess(input: {
  orgId: string
  storeId: string
  reason?: string
}): Promise<{ ok: boolean; requestId: string; status: "pending" } | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId: string; storeId: string; reason?: string },
    { ok: boolean; requestId: string; status: "pending" }
  >(functions, "requestStoreAccess")
  const result = await callable(input)
  return result.data
}

export async function reviewStoreAccessRequest(input: {
  orgId: string
  requestId: string
  decision: "approved" | "denied"
  note?: string
}): Promise<{ ok: boolean; status: "approved" | "denied" } | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId: string; requestId: string; decision: "approved" | "denied"; note?: string },
    { ok: boolean; status: "approved" | "denied" }
  >(functions, "reviewStoreAccessRequest")
  const result = await callable(input)
  return result.data
}

export async function reviewItemSubmission(input: {
  orgId: string
  submissionId: string
  decision: "approved" | "rejected" | "promoted"
  reviewNote?: string
  centralOverride?: {
    name?: string
    upc?: string
    defaultExpirationDays?: number
    photoUrl?: string
    photoAssetId?: string
  }
}): Promise<{ ok: boolean; submissionId: string; status: "approved" | "rejected" | "promoted" } | null> {
  if (!functions) return null
  const callable = httpsCallable<
    {
      orgId: string
      submissionId: string
      decision: "approved" | "rejected" | "promoted"
      reviewNote?: string
      centralOverride?: {
        name?: string
        upc?: string
        defaultExpirationDays?: number
        photoUrl?: string
        photoAssetId?: string
      }
    },
    { ok: boolean; submissionId: string; status: "approved" | "rejected" | "promoted" }
  >(functions, "reviewItemSubmission")
  const result = await callable(input)
  return result.data
}

export async function resetUserCredentials(input: {
  orgId: string
  targetUserId?: string
  targetEmail?: string
  revokeSessions?: boolean
  generateResetLink?: boolean
}): Promise<{
  ok: boolean
  orgId: string
  targetUserId: string
  targetEmail: string
  resetLink?: string | null
  revokedSessions: boolean
} | null> {
  if (!functions) return null
  const callable = httpsCallable<
    {
      orgId: string
      targetUserId?: string
      targetEmail?: string
      revokeSessions?: boolean
      generateResetLink?: boolean
    },
    {
      ok: boolean
      orgId: string
      targetUserId: string
      targetEmail: string
      resetLink?: string | null
      revokedSessions: boolean
    }
  >(functions, "resetUserCredentials")
  const result = await callable(input)
  return result.data
}

export async function savePublicSiteContentByCallable(input: {
  privacyContent?: string
  termsContent?: string
  contactEmail?: string
  contactPhone?: string
  faq?: Array<{ id?: string; question?: string; answer?: string }>
}): Promise<{ ok: boolean } | null> {
  if (!functions) return null
  const callable = httpsCallable<
    {
      privacyContent?: string
      termsContent?: string
      contactEmail?: string
      contactPhone?: string
      faq?: Array<{ id?: string; question?: string; answer?: string }>
    },
    { ok: boolean }
  >(functions, "savePublicSiteContent")
  const result = await callable(input)
  return result.data
}

export async function createCheckoutSession(input: {
  orgId: string
  priceId: string
  successUrl: string
  cancelUrl: string
  trialFromPlanDays?: number
}): Promise<{ ok: boolean; url?: string; pending?: boolean; sessionDocPath: string } | null> {
  if (!functions) return null
  const callable = httpsCallable<
    {
      orgId: string
      priceId: string
      successUrl: string
      cancelUrl: string
      trialFromPlanDays?: number
    },
    { ok: boolean; url?: string; pending?: boolean; sessionDocPath: string }
  >(functions, "createStripeCheckoutSession")
  const result = await callable(input)
  return result.data
}

export async function createEmbeddedCheckoutSession(input: {
  orgId: string
  priceId: string
  returnUrl: string
  trialFromPlanDays?: number
}): Promise<{
  ok: boolean
  clientSecret?: string | null
  url?: string | null
  sessionId?: string | null
  pending?: boolean
  sessionDocPath: string
} | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId: string; priceId: string; returnUrl: string; trialFromPlanDays?: number },
    {
      ok: boolean
      clientSecret?: string | null
      url?: string | null
      sessionId?: string | null
      pending?: boolean
      sessionDocPath: string
    }
  >(functions, "createStripeEmbeddedCheckoutSession")
  const result = await callable(input)
  return result.data
}

export async function getCheckoutSessionStatus(input: {
  orgId: string
  sessionId: string
}): Promise<{
  ok: boolean
  sessionId: string
  status: string
  paymentStatus: string
  mode: string
  customerEmail?: string | null
  billingUpdated: boolean
  subscriptionStatus: string
  planName?: string | null
  priceId?: string | null
  currentPeriodEnd?: string | null
  orgId: string
} | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId: string; sessionId: string },
    {
      ok: boolean
      sessionId: string
      status: string
      paymentStatus: string
      mode: string
      customerEmail?: string | null
      billingUpdated: boolean
      subscriptionStatus: string
      planName?: string | null
      priceId?: string | null
      currentPeriodEnd?: string | null
      orgId: string
    }
  >(functions, "getStripeCheckoutSessionStatus")
  const result = await callable(input)
  return result.data
}

export async function createBillingPortalSession(input: {
  orgId: string
  returnUrl: string
}): Promise<{ ok: boolean; url?: string; pending?: boolean; sessionDocPath: string } | null> {
  if (!functions) return null
  const callable = httpsCallable<{ orgId: string; returnUrl: string }, { ok: boolean; url?: string; pending?: boolean; sessionDocPath: string }>(
    functions,
    "createStripePortalSession"
  )
  const result = await callable(input)
  return result.data
}

export async function reconcileOrganizationBilling(input: {
  orgId: string
}): Promise<{
  ok: boolean
  orgId: string
  subscriptionStatus: string
  planName: string
  planTier: "starter" | "growth" | "pro" | "custom"
  priceId?: string | null
  stripeProductId?: string | null
  currentPeriodEnd?: string | null
} | null> {
  if (!functions) return null
  const callable = httpsCallable<
    { orgId: string },
    {
      ok: boolean
      orgId: string
      subscriptionStatus: string
      planName: string
      planTier: "starter" | "growth" | "pro" | "custom"
      priceId?: string | null
      stripeProductId?: string | null
      currentPeriodEnd?: string | null
    }
  >(functions, "reconcileOrganizationBilling")
  const result = await callable(input)
  return result.data
}

export async function listPublicStripePlans(
  input: ListPublicStripePlansRequest = {}
): Promise<ListPublicStripePlansResponse | null> {
  if (!functions) return null
  const callable = httpsCallable<ListPublicStripePlansRequest, ListPublicStripePlansResponse>(
    functions,
    "listPublicStripePlans"
  )
  const result = await callable(input)
  return result.data
}
