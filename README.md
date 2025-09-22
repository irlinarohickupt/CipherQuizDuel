# CipherQuizDuel — Private Quiz Duels with Public Winner 🧩🕵️‍♂️

A compact FHEVM-powered contract for **two‑player quiz duels**. Each player submits an array of **encrypted answers**; the contract tallies **encrypted scores** and reveals **only the winner code** `1 | 2 | 3 (draw)` via a public decrypt handle. Individual scores remain private and are decryptable **only by the respective player** through the Relayer SDK.

---

## ✨ Highlights

* 🔐 **Fully private answers** — players send `externalEuint8[]`; no plaintext options or scores appear on chain.
* 🧮 **Encrypted scoring** — per‑question match: `eq(answer[i], correct[i])` → encrypted sum in `euint16`.
* 🏁 **Public winner only** — after both submit, the contract computes winner under FHE and exposes a **publicly decryptable** handle for codes `1=p1`, `2=p2`, `3=draw`.
* 👥 **Duel lifecycle** — owner uploads quizzes; any user can start a duel for a given quiz against an opponent.
* 🔑 **Per‑player privacy** — each player can `userDecrypt` only their own score handle.
* 🧭 **No FHE in views** — all homomorphic ops are performed in non‑view functions.

---

## 🛠 Tech Stack

* **Solidity** `^0.8.24`
* **Zama FHEVM** `@fhevm/solidity/lib/FHE.sol` + `SepoliaConfig`
* **Relayer SDK (JS)** `@zama-fhe/relayer-sdk` (CDN)
* **Ethers** v6.15.0 (ESM)
* **Network**: Sepolia testnet (`11155111`)
* **Relayer**: `https://relayer.testnet.zama.cloud`
* **KMS (Sepolia)**: `0x1364cBBf2cDF5032C47d8226a6f6FBD2AFCDacAC`

> Uses only the official Zama libraries/SDK; no deprecated packages.

---

## 🚀 Quick Start

**Prereqs**: Node.js 18+, MetaMask (Sepolia + test ETH), static server **with COOP/COEP** headers.

```bash
npm install
npx hardhat compile

# deploy to Sepolia
npx hardhat run scripts/deploy.ts --network sepolia
```

Set `CONTRACT_ADDRESS` in the frontend and run your SPA:

```bash
node server.js
# open http://localhost:3000
```

---

## 🧩 How It Works

1. **Owner** creates a quiz: `createQuiz(uint8[] correctAnswers)` (answers are public uint8s, e.g., option indices 0‑255).
2. **Start a duel**: any user calls `startDuel(quizId, opponent)` → emits `DuelCreated`.
3. **Players submit** encrypted answers via `submitAnswers(duelId, externalEuint8[] encAnswers, bytes proof)`.
4. After both sides submit, the contract **privately compares scores** and publishes a **public winner handle**; scores stay private.
5. Players can fetch their own **score handle** and decrypt it with **userDecrypt**.

> Exactly one submission per player per duel is enforced.

---

## 🔌 Frontend Flow (Relayer SDK)

**Encrypt answers**

```ts
import { initSDK, createInstance, SepoliaConfig } from "@zama-fhe/relayer-sdk";

await initSDK();
const relayer = await createInstance({ ...SepoliaConfig, network: window.ethereum, relayerUrl: RELAYER_URL });

// answers: number[] of length N with values 0..255
const buf = relayer.createEncryptedInput(CONTRACT_ADDRESS, user);
for (const a of answers) buf.add8(a);
const { handles, inputProof } = await buf.encrypt();

// submit: handles is bytes32[] mapping to externalEuint8[] in ABI
await contract.submitAnswers(duelId, handles, inputProof);
```

**Publicly read winner**

```ts
// Option A: read from WinnerDeclared event after both players submit
// Option B: call getWinnerHandle(duelId)
const winnerHandle = await contract.getWinnerHandle(duelId);

const out = await relayer.publicDecrypt([{ handle: winnerHandle, contractAddress: CONTRACT_ADDRESS }]);
const code = Number(out[winnerHandle]); // 1=p1, 2=p2, 3=draw
```

**Privately read your score**

```ts
const scoreHandle = await contract.getMyScoreHandle(duelId);

// EIP-712 user decrypt token
const kp = relayer.generateKeypair();
const startTs = Math.floor(Date.now()/1000).toString();
const validDays = "7";
const eip712 = relayer.createEIP712(kp.publicKey, [CONTRACT_ADDRESS], startTs, validDays);
const sig = await signer.signTypedData(
  eip712.domain,
  { UserDecryptRequestVerification: eip712.types.UserDecryptRequestVerification },
  eip712.message
);

const out = await relayer.userDecrypt(
  [{ handle: scoreHandle, contractAddress: CONTRACT_ADDRESS }],
  kp.privateKey, kp.publicKey, sig, [CONTRACT_ADDRESS], await signer.getAddress(), startTs, validDays
);
const myScore = Number(out[scoreHandle]); // 0..N
```

---

## 🧠 Contract Overview

**File:** `contracts/CipherQuizDuel.sol`

* **Quizzes**

  * `createQuiz(uint8[] correctAnswers)` — store public correct answers for a quiz.
  * `getQuizQuestionsCount(quizId)` — number of questions.

* **Duels**

  * `startDuel(quizId, opponent)` — creates a duel and initializes empty encrypted scores.
  * `submitAnswers(duelId, externalEuint8[] encAnswers, bytes proof)` — imports answers, tallies encrypted score, emits `AnswersSubmitted`.
  * When both players have submitted: compute winner with `FHE.gt`, `FHE.or`, `FHE.select`; mark **publicly decryptable** and emit `WinnerDeclared`.

* **Views for UI**

  * `getDuelInfo(duelId)` — participants, quizId, submit flags, finished flag.
  * `getWinnerHandle(duelId)` — public handle to decrypt winner.
  * `getMyScoreHandle(duelId)` — private handle for caller's own score.

> All scoring and comparisons are encrypted (`euint16`, `euint8`, `FHE.eq/add/select/gt/or`). The contract issues `allowThis` for reuse and `allow` to players for private decryption.

---

## 🔊 Events

* `QuizCreated(uint256 quizId, uint256 numQuestions)`
* `DuelCreated(uint256 duelId, uint256 quizId, address p1, address p2)`
* `AnswersSubmitted(uint256 duelId, address player, bytes32 scoreHandle)`
* `WinnerDeclared(uint256 duelId, bytes32 winnerHandle)`

Winner codes: `1 = player1`, `2 = player2`, `3 = draw`.

---

## 🧪 Testing Tips

* Ensure `encAnswers.length` exactly matches quiz length.
* Try edge cases: all wrong, all correct, perfect tie.
* Make sure each answer is within **0..255** before `add8`.
* Use `staticCall` to pre‑validate transactions where helpful.
* COOP/COEP headers are required for Relayer WASM workers.

---

## 📁 Project Structure

```bash
.
├─ index.html                         # SPA (frontend)
├─ contracts/
│  └─ CipherQuizDuel.sol             # FHEVM smart contract
├─ server.js                          # Dev server with COOP/COEP headers
├─ scripts/, tasks/, test/            # Optional Hardhat helpers
├─ package.json
└─ README.md
```

---

## 🔒 Security Notes

* Answers and scores remain encrypted; only the **winner code** is public.
* One submission per player per duel; add Sybil/abuse controls off‑chain if needed.
* Demo project — not audited. Do not commit private keys or seed phrases.

---

## 🔧 Frontend Constants

* `CONTRACT_ADDRESS` — deployed `CipherQuizDuel` address
* `RELAYER_URL` — `https://relayer.testnet.zama.cloud`
* `KMS_ADDRESS` — Sepolia KMS (`0x1364...cAC`)
* Chain ID — **Sepolia (11155111)**

---

## 📚 References

* Zama **FHEVM Solidity** Library
* Zama **Relayer SDK** Guides (arrays, user vs public decrypt)
* Zama Protocol / Whitepaper
* Ethers v6 (ESM)

---

## 📄 License

MIT — see `LICENSE`.

