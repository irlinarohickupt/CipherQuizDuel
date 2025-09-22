// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/* Zama fhevm Solidity library */
import {FHE, ebool, euint8, euint16, externalEuint8} from "@fhevm/solidity/lib/FHE.sol";
/* Sepolia config — адреса KMS/Oracle/ACL */
import {SepoliaConfig} from "@fhevm/solidity/config/ZamaConfig.sol";

/**
 * @title CipherQuizDuel
 * @notice Дуэль из N вопросов с приватным подсчётом очков. Публично объявляется только победитель.
 *         Индивидуальные счета доступны участникам через userDecrypt (по handle).
 *
 * Winner code: 1 = player1, 2 = player2, 3 = draw.
 */
contract CipherQuizDuel is SepoliaConfig {
    /* ───── Ownable ───── */
    address public owner;
    modifier onlyOwner() {
        require(msg.sender == owner, "Not owner");
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Zero owner");
        owner = newOwner;
    }

    function version() external pure returns (string memory) {
        return "CipherQuizDuel/1.0.0-sepolia";
    }

    /* ───── Викторины ───── */

    struct Quiz {
        uint8[] answers; // публичные правильные ответы (каждый 0..255)
        bool exists;
    }

    uint256 public quizzesCount;
    mapping(uint256 => Quiz) private _quizzes;

    event QuizCreated(uint256 indexed quizId, uint256 numQuestions);

    /// @notice Создать викторину: массив правильных ответов (каждый — uint8).
    function createQuiz(uint8[] calldata correctAnswers) external onlyOwner returns (uint256 quizId) {
        require(correctAnswers.length > 0, "Empty quiz");
        quizId = ++quizzesCount;
        Quiz storage q = _quizzes[quizId];
        q.exists = true;
        q.answers = correctAnswers; // calldata -> storage (копирование массива)
        emit QuizCreated(quizId, correctAnswers.length);
    }

    function getQuizQuestionsCount(uint256 quizId) external view returns (uint256) {
        require(_quizzes[quizId].exists, "Quiz not found");
        return _quizzes[quizId].answers.length;
    }

    /* ───── Дуэли ───── */

    struct Duel {
        address p1;
        address p2;
        uint256 quizId;
        bool p1Submitted;
        bool p2Submitted;
        bool finished;
        // приватные счета (handles)
        euint16 p1Score;
        euint16 p2Score;
        // публично дешифруемый победитель (1/2/3)
        euint8 winner;
    }

    uint256 public duelsCount;
    mapping(uint256 => Duel) private _duels;

    event DuelCreated(uint256 indexed duelId, uint256 indexed quizId, address indexed p1, address p2);
    event AnswersSubmitted(uint256 indexed duelId, address indexed player, bytes32 scoreHandle);
    event WinnerDeclared(uint256 indexed duelId, bytes32 winnerHandle); // 1=p1, 2=p2, 3=draw

    /// @notice Создать дуэль между msg.sender (p1) и opponent (p2) на базе викторины quizId.
    function startDuel(uint256 quizId, address opponent) external returns (uint256 duelId) {
        require(_quizzes[quizId].exists, "Quiz not found");
        require(opponent != address(0), "Zero opponent");
        require(opponent != msg.sender, "Self duel");

        duelId = ++duelsCount;
        _duels[duelId] = Duel({
            p1: msg.sender,
            p2: opponent,
            quizId: quizId,
            p1Submitted: false,
            p2Submitted: false,
            finished: false,
            p1Score: euint16.wrap(bytes32(0)), // заполнится при сабмите
            p2Score: euint16.wrap(bytes32(0)),
            winner: euint8.wrap(bytes32(0))
        });

        emit DuelCreated(duelId, quizId, msg.sender, opponent);
    }

    /// @notice Игрок отправляет свой массив зашифрованных ответов.
    /// @param duelId ID дуэли
    /// @param encAnswers массив externalEuint8 (длины = количеству вопросов)
    /// @param proof ZKPoK аттестация от Gateway (обязан быть не пуст)
    function submitAnswers(
        uint256 duelId,
        externalEuint8[] calldata encAnswers,
        bytes calldata proof
    ) external returns (euint16 myScoreCt) {
        Duel storage d = _duels[duelId];
        require(d.p1 != address(0), "Duel not found");
        require(!d.finished, "Duel finished");
        require(proof.length > 0, "Empty proof");

        Quiz storage q = _quizzes[d.quizId];
        uint256 n = q.answers.length;
        require(encAnswers.length == n, "Length mismatch");

        bool isP1;
        if (msg.sender == d.p1) {
            require(!d.p1Submitted, "Already submitted");
            isP1 = true;
        } else if (msg.sender == d.p2) {
            require(!d.p2Submitted, "Already submitted");
            isP1 = false;
        } else {
            revert("Not a player");
        }

        // Считаем приватный счёт: sum(eq(answer[i], correct[i]))
        euint16 score = FHE.asEuint16(0);
        for (uint256 i = 0; i < n; i++) {
            euint8 ans = FHE.fromExternal(encAnswers[i], proof);
            ebool ok = FHE.eq(ans, FHE.asEuint8(q.answers[i]));
            euint16 inc = FHE.select(ok, FHE.asEuint16(1), FHE.asEuint16(0));
            score = FHE.add(score, inc);
        }

        // ACL: контракту — для последующих вычислений; игроку — для userDecrypt
        FHE.allowThis(score);
        FHE.allow(score, msg.sender);

        if (isP1) {
            d.p1Score = score;
            d.p1Submitted = true;
        } else {
            d.p2Score = score;
            d.p2Submitted = true;
        }

        emit AnswersSubmitted(duelId, msg.sender, FHE.toBytes32(score));

        // Если оба ответили — вычисляем победителя и публикуем только winner
        if (d.p1Submitted && d.p2Submitted && !d.finished) {
            ebool p1gt = FHE.gt(d.p1Score, d.p2Score);
            ebool p2gt = FHE.gt(d.p2Score, d.p1Score);
            ebool anyGt = FHE.or(p1gt, p2gt);

            euint8 winner12 = FHE.select(p1gt, FHE.asEuint8(1), FHE.asEuint8(2)); // 1 или 2
            euint8 winner = FHE.select(anyGt, winner12, FHE.asEuint8(3)); // иначе 3=ничья

            FHE.allowThis(winner);
            FHE.makePubliclyDecryptable(winner); // любой может publicDecrypt(...) winner

            d.winner = winner;
            d.finished = true;

            emit WinnerDeclared(duelId, FHE.toBytes32(winner));
        }

        return score;
    }

    /* ───── Геттеры под фронт ───── */

    /// @notice Параметры дуэли (без приватных значений)
    function getDuelInfo(
        uint256 duelId
    )
        external
        view
        returns (address p1, address p2, uint256 quizId, bool p1Submitted, bool p2Submitted, bool finished)
    {
        Duel storage d = _duels[duelId];
        require(d.p1 != address(0), "Duel not found");
        return (d.p1, d.p2, d.quizId, d.p1Submitted, d.p2Submitted, d.finished);
    }

    /// @notice Handle победителя (1=p1, 2=p2, 3=ничья). Помечен как публично дешифруемый.
    function getWinnerHandle(uint256 duelId) external view returns (bytes32) {
        Duel storage d = _duels[duelId];
        require(d.p1 != address(0), "Duel not found");
        require(d.finished, "Not finished");
        return FHE.toBytes32(d.winner);
    }

    /// @notice Ваш приватный handle счёта для userDecrypt.
    function getMyScoreHandle(uint256 duelId) external view returns (bytes32) {
        Duel storage d = _duels[duelId];
        require(d.p1 != address(0), "Duel not found");
        if (msg.sender == d.p1) {
            require(d.p1Submitted, "Not submitted");
            return FHE.toBytes32(d.p1Score);
        }
        if (msg.sender == d.p2) {
            require(d.p2Submitted, "Not submitted");
            return FHE.toBytes32(d.p2Score);
        }
        revert("Not a player");
    }
}
