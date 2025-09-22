import { DeployFunction } from "hardhat-deploy/types";
import { HardhatRuntimeEnvironment } from "hardhat/types";

/**
 * Deploys CipherQuizDuel and (optionally) seeds initial quizzes.
 *
 * Optional seeding sources:
 *  - hre.network.config.initialQuizzes: number[][] where each inner array is a quiz answers list (uint8 values 0..255)
 *  - env QUIZZES_JSON: JSON stringified number[][], e.g. "[[1,2,3],[0,1,1,2]]"
 *
 * Example:
 *   QUIZZES_JSON='[[1,2,3],[0,1,1,2]]' yarn hardhat deploy --network sepolia --tags CipherQuizDuel
 */
const func: DeployFunction = async function (hre: HardhatRuntimeEnvironment) {
  const { deployments, getNamedAccounts, network, run } = hre;
  const { deploy, log, execute } = deployments;
  const { deployer } = await getNamedAccounts();

  log(`\n🚀 Deploying CipherQuizDuel from ${deployer} on ${network.name}...`);

  const deployed = await deploy("CipherQuizDuel", {
    from: deployer,
    args: [], // constructor has no args
    log: true,
    waitConfirmations: network.live ? 3 : 1,
  });

  log(`✅ CipherQuizDuel deployed at: ${deployed.address}`);

  // ──────────────────────────────────────────────────────────────
  // Optional: Etherscan/Sourcify verification (best-effort)
  // ──────────────────────────────────────────────────────────────
  if (network.live) {
    try {
      await run("verify:verify", {
        address: deployed.address,
        constructorArguments: [],
      });
      log("🔎 Verified on block explorer (if supported).");
    } catch (e: any) {
      const msg = e?.message || String(e);
      if (!msg.includes("Already Verified")) {
        log(`⚠️ Verification skipped: ${msg}`);
      } else {
        log("ℹ️ Already verified.");
      }
    }
  }

  // ──────────────────────────────────────────────────────────────
  // Optional: seed initial quizzes
  // Priority: network.config.initialQuizzes, then QUIZZES_JSON env
  // ──────────────────────────────────────────────────────────────
  type QuizArr = number[][];
  const fromNet: QuizArr | undefined = (network.config as any)?.initialQuizzes;
  const fromEnv: QuizArr = (() => {
    const raw = process.env.QUIZZES_JSON;
    if (!raw) return [];
    try {
      const parsed = JSON.parse(raw);
      if (!Array.isArray(parsed)) return [];
      return parsed.map((arr: any) => (Array.isArray(arr) ? arr.map((x: any) => Number(x)) : []));
    } catch (e) {
      log(`⚠️ Invalid QUIZZES_JSON env: ${(e as any)?.message ?? e}`);
      return [];
    }
  })();

  const initialQuizzes: QuizArr = [...(fromNet ?? []), ...fromEnv];

  const isByte = (v: number) => Number.isFinite(v) && v >= 0 && v <= 255 && (v | 0) === v;

  if (initialQuizzes.length > 0) {
    log(`🧩 Seeding ${initialQuizzes.length} quiz(es)...`);
    for (let i = 0; i < initialQuizzes.length; i++) {
      const answers = initialQuizzes[i];
      if (!answers || answers.length === 0) {
        log(`  • Skip quiz[${i}] (empty answers)`);
        continue;
      }
      if (!answers.every(isByte)) {
        log(`  • Skip quiz[${i}] (answers must be uint8 0..255)`);
        continue;
      }
      try {
        await execute("CipherQuizDuel", { from: deployer, log: true }, "createQuiz", answers);
        log(`  • Quiz[${i}] created with ${answers.length} question(s).`);
      } catch (e: any) {
        log(`  • ⚠️ Failed to create quiz[${i}]: ${e?.message ?? e}`);
      }
    }
  } else {
    log("ℹ️ No initial quizzes supplied (skipping seed).");
  }
};

export default func;
func.id = "deploy_cipher_quiz_duel"; // unique id to avoid re-execution
func.tags = ["CipherQuizDuel", "Quiz", "FHEVM"];
