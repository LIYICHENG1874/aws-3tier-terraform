-- アプリのログイン情報を保存する。MySQL に接続するユーザー portal とは別に管理する。
CREATE TABLE IF NOT EXISTS users (
    username VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
    password_hash VARCHAR(100) NOT NULL,
    user_role ENUM('EMPLOYEE', 'OPERATOR') NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- 依頼ごとに現在の状態を保持する。申請者は users に登録済みのユーザーに限定する。
CREATE TABLE IF NOT EXISTS tickets (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    title VARCHAR(120) NOT NULL,
    category VARCHAR(16) NOT NULL,
    environment VARCHAR(8) NOT NULL,
    details TEXT NOT NULL,
    requester VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    status ENUM('OPEN', 'WORKING', 'DONE') NOT NULL DEFAULT 'OPEN',
    created_at TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    FOREIGN KEY (requester) REFERENCES users(username),
    -- 申請者別の一覧と全体の一覧で、更新日時を使った検索に備える。
    INDEX by_requester (requester, updated_at),
    INDEX by_activity (updated_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- 状態を変えるたびに履歴を追加し、誰がいつ対応したかを依頼番号から追えるようにする。
CREATE TABLE IF NOT EXISTS ticket_history (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    ticket_id BIGINT NOT NULL,
    actor VARCHAR(32) CHARACTER SET ascii COLLATE ascii_bin NOT NULL,
    status VARCHAR(12) NOT NULL,
    occurred_at TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    FOREIGN KEY (ticket_id) REFERENCES tickets(id),
    FOREIGN KEY (actor) REFERENCES users(username),
    INDEX timeline (ticket_id, id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
