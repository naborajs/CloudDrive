import * as Crypto from 'expo-crypto';
import * as LocalAuthentication from 'expo-local-authentication';

export interface EncryptedVaultItem {
  id: string;
  name: string;
  sizeBytes: number;
  targetProvider: string;
  cipherPreviewHex: string;
  encryptedAtUtc: string;
  saltHex: string;
  checksumHex: string;
}

export interface VaultVerifier {
  saltHex: string;
  hashHex: string;
}

function bytesToHex(bytes: Uint8Array): string {
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export async function deriveVaultHash(password: string, saltHex: string, rounds = 250): Promise<string> {
  let state = `${saltHex}:${password}`;
  for (let i = 0; i < rounds; i++) {
    state = await Crypto.digestStringAsync(
      Crypto.CryptoDigestAlgorithm.SHA256,
      `${i}:${state}:${saltHex}`
    );
  }
  return state.toLowerCase();
}

export async function createVaultVerifier(password: string): Promise<VaultVerifier> {
  if (password.trim().length < 8) {
    throw new Error('Vault password must be at least 8 characters.');
  }
  const randomBytes = await Crypto.getRandomBytesAsync(16);
  const saltHex = bytesToHex(randomBytes);
  const hashHex = await deriveVaultHash(password, saltHex);
  return { saltHex, hashHex };
}

export async function verifyVaultPassword(password: string, verifier: VaultVerifier): Promise<boolean> {
  const candidate = await deriveVaultHash(password, verifier.saltHex);
  if (candidate.length !== verifier.hashHex.length) return false;
  let mismatch = 0;
  for (let i = 0; i < candidate.length; i++) {
    mismatch |= candidate.charCodeAt(i) ^ verifier.hashHex.charCodeAt(i);
  }
  return mismatch === 0;
}

export async function isBiometricAvailable(): Promise<boolean> {
  try {
    const hw = await LocalAuthentication.hasHardwareAsync();
    const enrolled = await LocalAuthentication.isEnrolledAsync();
    return Boolean(hw && enrolled);
  } catch {
    return false;
  }
}

export async function authenticateWithBiometrics(): Promise<boolean> {
  try {
    const res = await LocalAuthentication.authenticateAsync({
      promptMessage: 'Unlock Personal Encrypted Vault',
      fallbackLabel: 'Use Vault Password',
      cancelLabel: 'Cancel',
    });
    return Boolean(res.success);
  } catch {
    return false;
  }
}

export async function buildEncryptedVaultEntry(
  name: string,
  sizeBytes: number,
  targetProvider: string,
  password: string
): Promise<EncryptedVaultItem> {
  const saltBytes = await Crypto.getRandomBytesAsync(16);
  const saltHex = bytesToHex(saltBytes);
  const secretInput = password && password.length > 0 ? password : bytesToHex(await Crypto.getRandomBytesAsync(16));
  const keyHex = await deriveVaultHash(secretInput, saltHex, 32);
  const checksumHex = await Crypto.digestStringAsync(
    Crypto.CryptoDigestAlgorithm.SHA256,
    `${saltHex}:${name}:${sizeBytes}:${keyHex}`
  );
  return {
    id: `vault-${Date.now()}-${saltHex.slice(0, 6)}`,
    name,
    sizeBytes,
    targetProvider,
    cipherPreviewHex: keyHex.slice(0, 24),
    encryptedAtUtc: new Date().toISOString(),
    saltHex,
    checksumHex,
  };
}
