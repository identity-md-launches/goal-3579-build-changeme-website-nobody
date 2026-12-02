/** Shared component contract v1. Runtime values come from core/*.mjs and each adapter. */
export type Hex = `0x${string}`;
export type Hash = Hex;
export type Address = Hex;
export type Request = (args: { method: string; params: unknown[] }) => Promise<unknown>;
export interface Block { number: bigint; hash: Hash; parentHash: Hash; timestamp: bigint }
export interface Notice { code: string; message: string }
export interface DeploymentManifest {
  schemaVersion: 1; chainId: 1n; address: Address; inceptionBlock: bigint;
  inceptionBlockHash: Hash; runtimeKeccak256: Hash; abiKeccak256: Hash; sourceHash: string;
}
export interface VerifiedDeployment {
  status: 'verified'; reason: null; manifest: DeploymentManifest; verifiedAt: Block;
}
export type DeploymentState = VerifiedDeployment | {
  status: 'read-only'; reason: string; manifest: null; verifiedAt: null;
};
export interface Message {
  round: bigint; slot: bigint; author: Address; message: string;
  paid: bigint | null; tokenId: bigint | null;
}
export interface RoundInfo {
  round: bigint; count: bigint; contributed: bigint; requestId: Hash; resultHash: Hash;
  orderedAt: bigint; failedAt: bigint; pending: boolean; failed: boolean; succeeded: boolean;
  uri: string; originalParent: Hex;
}
export interface Failure { status: bigint; reason: Hash; answered: boolean }
export interface ProofBinding {
  chainId: 1n; address: Address; round: bigint; requestId: Hash; resultHash: Hash; uri: string;
}
export interface Snapshot {
  chainId: 1n; address: Address; block: Block; currentRound: bigint;
  lastSuccessfulRound: bigint; lastVersionRound: bigint; round: RoundInfo;
  failure: Failure; messages: Message[]; proofRecoveryAt: bigint;
  prices: { open: bigint; continue: bigint }; lastSuccess: ProofBinding | null;
}
export interface HistoryEntry extends ProofBinding {
  cid: string | null; resultBlock: Block; versionBlock: Block | null;
}
export interface History { block: Block | null; entries: HistoryEntry[] }
export interface AccountFunds { address: Address; balance: bigint; allowance: bigint; block: Block }
export interface Account {
  status: 'disconnected' | 'connecting' | 'connected' | 'wrong-chain' | 'rejected' | 'unavailable' | 'error';
  address: Address | null; chainId: bigint | null; balance: bigint | null; allowance: bigint | null;
  block: Block | null; error: Notice | null;
}
export type EngineActionKind = 'add' | 'retry' | 'recoverProof' | 'skip' | 'save' | 'markTimedOut';
export type ActionKind = EngineActionKind | 'clearAllowance';
export type ActionIntent = { kind: 'add'; message: string; push: boolean } |
  { kind: 'retry'; parent: string } | { kind: Exclude<ActionKind, 'add' | 'retry'> };
export interface ArithmeticQuote {
  kind: EngineActionKind; action: Hash | null; price: bigint; messageDue: bigint; due: bigint;
  ordersBuild: boolean; requiresProof: boolean;
}
export interface Quote {
  id: Hash; intent: ActionIntent; chainId: 1n; address: Address; account: Address; block: Block;
  round: bigint; requestId: Hash; lastSuccessHash: Hash; proofHash: Hash | null;
  action: Hash | null; price: bigint; contributed: bigint; due: bigint;
  balance: bigint; allowance: bigint; to: Address; calldata: Hex; gasEstimate: bigint;
  ordersBuild: boolean; requiresProof: boolean;
}
export interface Action {
  status: 'idle' | 'preparing' | 'review' | 'approving' | 'approval-pending' | 'simulating' |
    'awaiting-signature' | 'pending' | 'confirmed' | 'cancelled' | 'stale' | 'error';
  kind: ActionKind | null; quote: Quote | null; approvalHash: Hash | null;
  transactionHash: Hash | null; error: Notice | null;
}
export interface Proof {
  status: 'idle' | 'loading' | 'verified' | 'unavailable' | 'error'; binding: ProofBinding | null;
  bytes: Uint8Array | null; hex: Hex | null; jobId: string | null; sourceUrl: string | null;
  error: Notice | null;
}
export interface View {
  chatOpen: boolean; selectedRound: bigint | null; message: string; retryParent: string;
  notice: Notice | null;
}
export interface ShellState {
  apiVersion: 1; deployment: DeploymentState; snapshot: Snapshot | null; history: History;
  account: Account; proof: Proof; action: Action; view: View;
}
export interface Completion {
  requestId: Hash; status: bigint; resultHash: Hash; uri: string; delivered: boolean; block: Block;
}
export interface Reader {
  readSnapshot(options?: { signal?: AbortSignal }): Promise<Snapshot>;
  readHistory(options?: { signal?: AbortSignal; previous?: History }): Promise<History>;
  readAccount(address: Address, options?: { signal?: AbortSignal; block?: Block }): Promise<AccountFunds>;
  findCompletion(binding: ProofBinding, options?: { signal?: AbortSignal }): Promise<Completion | null>;
  destroy(): void;
}
export interface ProofClient {
  load(binding: ProofBinding, options?: { signal?: AbortSignal }): Promise<Proof>;
  clear(): void;
}
export interface Wallet {
  connect(): Promise<Account>;
  switchChain(): Promise<Account>;
  disconnect(): void;
  prepare(intent: ActionIntent): Promise<Quote>;
  execute(quoteId: Hash): Promise<Action>;
  cancel(): void;
  destroy(): void;
}
export type FrameSelection = { kind: 'saved'; round: bigint; cid: string } | { kind: 'live' };
export interface FrameStatus {
  status: 'empty' | 'loading' | 'loaded' | 'blocked' | 'error'; url: string | null; reason: string | null;
}
export interface Frame {
  show(selection: FrameSelection): void | Promise<void>;
  clear(reason?: string): void;
  destroy(): void;
}
export interface ViewController { render(state: ShellState): void; destroy(): void }
