import { deepFreeze } from './values.mjs';
export const API_VERSION = 1;
export const CHAIN_ID = 1n;
export const CHAIN_ID_HEX = '0x1';
export const IMD_ADDRESS = '0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7';
export const INTAKE_ADDRESS = '0xa43e6f75ee006411f79ac1c84120606c2330de82';
export const IMD_DECIMALS = 18;
export const TIMEOUT_SECONDS = 86400n;
export const MAX_PROOF_BYTES = 32768;
export const MAX_MESSAGE_BYTES = 80;
export const ZERO_HASH = '0x' + '00'.repeat(32);
export const ACTION_OPEN = '0x6a6f622e6f70656e406a6f622d3100000000000000000000000000000000000000';
export const ACTION_CONTINUE = '0x6a6f622e636f6e74696e7565406a6f622d3100000000000000000000000000000000';
export const DEPLOYMENT_PATH = '/deployment.json';
export const LIVE_SITE_URL = 'https://made-by-chat.imd.site/';
export const IPFS_ORIGIN = 'https://imd-ipfs.xyz';
export const FRAME_ORIGINS = deepFreeze(['https://made-by-chat.imd.site', IPFS_ORIGIN]);
export const FRAME_POLICY = deepFreeze({
  sandbox: 'allow-scripts', referrerPolicy: 'no-referrer',
  allow: "camera 'none'; microphone 'none'; geolocation 'none'; payment 'none'; usb 'none'; clipboard-read 'none'; clipboard-write 'none'; fullscreen 'none'",
});
