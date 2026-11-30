// SPDX-License-Identifier: GPL-3.0-or-later

struct FocusSettingsStrings {
    let title: String
    let intention: String
    let session: String
    let hardLock: String
    let agenda: String
    let doNotDisturb: String
    let eyeBreaks: String
    let sessionHistory: String
    let blockList: String
    let alwaysAllow: String
    let mindfulPause: String
    let schedules: String
    let browserAccess: String
    let screenTime: String
    let retention: String
    let appLimits: String

    static func localized(_ language: AppLanguage) -> FocusSettingsStrings {
        switch language {
        case .enUS:
            return .init(title: "Focus", intention: "One thing", session: "Session", hardLock: "Hard lock",
                         agenda: "Today’s agenda", doNotDisturb: "Do Not Disturb", eyeBreaks: "Eye breaks",
                         sessionHistory: "Session history", blockList: "Block list", alwaysAllow: "Always allow",
                         mindfulPause: "Mindful pause", schedules: "Schedules", browserAccess: "Browser access",
                         screenTime: "Screen time", retention: "Recording & retention", appLimits: "Daily app limits")
        case .ptBR:
            return .init(title: "Foco", intention: "Uma prioridade", session: "Sessão", hardLock: "Bloqueio rígido",
                         agenda: "Agenda de hoje", doNotDisturb: "Não Perturbe", eyeBreaks: "Pausas para os olhos",
                         sessionHistory: "Histórico de sessões", blockList: "Lista de bloqueio", alwaysAllow: "Sempre permitir",
                         mindfulPause: "Pausa consciente", schedules: "Horários", browserAccess: "Acesso ao navegador",
                         screenTime: "Tempo de tela", retention: "Registro e retenção", appLimits: "Limites diários de apps")
        case .tr:
            return .init(title: "Odak", intention: "Tek öncelik", session: "Oturum", hardLock: "Kesin engel",
                         agenda: "Bugünün ajandası", doNotDisturb: "Rahatsız Etme", eyeBreaks: "Göz molaları",
                         sessionHistory: "Oturum geçmişi", blockList: "Engelleme listesi", alwaysAllow: "Her zaman izin ver",
                         mindfulPause: "Bilinçli mola", schedules: "Zamanlamalar", browserAccess: "Tarayıcı erişimi",
                         screenTime: "Ekran süresi", retention: "Kayıt ve saklama", appLimits: "Günlük uygulama sınırları")
        case .ru:
            return .init(title: "Фокусирование", intention: "Главная задача", session: "Сеанс", hardLock: "Строгая блокировка",
                         agenda: "Планы на сегодня", doNotDisturb: "Не беспокоить", eyeBreaks: "Отдых для глаз",
                         sessionHistory: "История сеансов", blockList: "Список блокировки", alwaysAllow: "Всегда разрешать",
                         mindfulPause: "Осознанная пауза", schedules: "Расписания", browserAccess: "Доступ к браузеру",
                         screenTime: "Экранное время", retention: "Запись и хранение", appLimits: "Дневные лимиты приложений")
        case .es:
            return .init(title: "Concentración", intention: "Una prioridad", session: "Sesión", hardLock: "Bloqueo estricto",
                         agenda: "Agenda de hoy", doNotDisturb: "No molestar", eyeBreaks: "Descansos para la vista",
                         sessionHistory: "Historial de sesiones", blockList: "Lista de bloqueo", alwaysAllow: "Permitir siempre",
                         mindfulPause: "Pausa consciente", schedules: "Horarios", browserAccess: "Acceso al navegador",
                         screenTime: "Tiempo de uso", retention: "Registro y conservación", appLimits: "Límites diarios de apps")
        case .sk:
            return .init(title: "Sústredenie", intention: "Jedna priorita", session: "Relácia", hardLock: "Prísne blokovanie",
                         agenda: "Dnešná agenda", doNotDisturb: "Nerušiť", eyeBreaks: "Prestávky pre oči",
                         sessionHistory: "História relácií", blockList: "Zoznam blokovaní", alwaysAllow: "Vždy povoliť",
                         mindfulPause: "Vedomá prestávka", schedules: "Rozvrhy", browserAccess: "Prístup k prehliadaču",
                         screenTime: "Čas pred obrazovkou", retention: "Záznam a uchovávanie", appLimits: "Denné limity apiek")
        case .de:
            return .init(title: "Fokus", intention: "Eine Priorität", session: "Sitzung", hardLock: "Strikte Sperre",
                         agenda: "Heutige Termine", doNotDisturb: "Nicht stören", eyeBreaks: "Pausen für die Augen",
                         sessionHistory: "Sitzungsverlauf", blockList: "Sperrliste", alwaysAllow: "Immer erlauben",
                         mindfulPause: "Achtsame Pause", schedules: "Zeitpläne", browserAccess: "Browserzugriff",
                         screenTime: "Bildschirmzeit", retention: "Aufzeichnung und Speicherung", appLimits: "Tägliche App-Limits")
        case .fr:
            return .init(title: "Concentration", intention: "Une priorité", session: "Session", hardLock: "Blocage strict",
                         agenda: "Agenda du jour", doNotDisturb: "Ne pas déranger", eyeBreaks: "Pauses visuelles",
                         sessionHistory: "Historique des sessions", blockList: "Liste de blocage", alwaysAllow: "Toujours autoriser",
                         mindfulPause: "Pause consciente", schedules: "Horaires", browserAccess: "Accès au navigateur",
                         screenTime: "Temps d’écran", retention: "Enregistrement et conservation", appLimits: "Limites quotidiennes des apps")
        case .it:
            return .init(title: "Concentrazione", intention: "Una priorità", session: "Sessione", hardLock: "Blocco rigido",
                         agenda: "Agenda di oggi", doNotDisturb: "Non disturbare", eyeBreaks: "Pause per gli occhi",
                         sessionHistory: "Cronologia delle sessioni", blockList: "Elenco dei blocchi", alwaysAllow: "Consenti sempre",
                         mindfulPause: "Pausa consapevole", schedules: "Orari", browserAccess: "Accesso al browser",
                         screenTime: "Tempo di utilizzo", retention: "Registrazione e conservazione", appLimits: "Limiti giornalieri delle app")
        case .ja:
            return .init(title: "集中", intention: "最優先のこと", session: "セッション", hardLock: "厳格なブロック",
                         agenda: "今日の予定", doNotDisturb: "おやすみモード", eyeBreaks: "目の休憩",
                         sessionHistory: "セッション履歴", blockList: "ブロックリスト", alwaysAllow: "常に許可",
                         mindfulPause: "意識的な一時停止", schedules: "スケジュール", browserAccess: "ブラウザへのアクセス",
                         screenTime: "スクリーンタイム", retention: "記録と保存期間", appLimits: "Appの利用時間制限")
        case .ko:
            return .init(title: "집중", intention: "한 가지 우선순위", session: "세션", hardLock: "엄격한 차단",
                         agenda: "오늘의 일정", doNotDisturb: "방해금지 모드", eyeBreaks: "눈 휴식",
                         sessionHistory: "세션 기록", blockList: "차단 목록", alwaysAllow: "항상 허용",
                         mindfulPause: "잠시 멈추기", schedules: "예약 차단", browserAccess: "브라우저 접근",
                         screenTime: "스크린 타임", retention: "기록 및 보관", appLimits: "하루 앱 사용 한도")
        case .uk:
            return .init(title: "Зосередження", intention: "Головне завдання", session: "Сеанс", hardLock: "Суворе блокування",
                         agenda: "Плани на сьогодні", doNotDisturb: "Не турбувати", eyeBreaks: "Відпочинок для очей",
                         sessionHistory: "Історія сеансів", blockList: "Список блокування", alwaysAllow: "Завжди дозволяти",
                         mindfulPause: "Усвідомлена пауза", schedules: "Розклади", browserAccess: "Доступ до браузера",
                         screenTime: "Екранний час", retention: "Запис і зберігання", appLimits: "Денні ліміти програм")
        case .zhHans:
            return .init(title: "专注", intention: "一件要事", session: "专注时段", hardLock: "严格锁定",
                         agenda: "今日日程", doNotDisturb: "勿扰模式", eyeBreaks: "眼睛休息",
                         sessionHistory: "专注记录", blockList: "屏蔽列表", alwaysAllow: "始终允许",
                         mindfulPause: "稍作停顿", schedules: "定时屏蔽", browserAccess: "浏览器访问权限",
                         screenTime: "屏幕使用时间", retention: "记录与保留", appLimits: "每日 App 使用限额")
        case .zhTW, .zhHK:
            return .init(title: "專注", intention: "一件要事", session: "專注時段", hardLock: "嚴格鎖定",
                         agenda: "今日行程", doNotDisturb: "勿擾模式", eyeBreaks: "眼睛休息",
                         sessionHistory: "專注記錄", blockList: "封鎖清單", alwaysAllow: "永遠允許",
                         mindfulPause: "稍作停頓", schedules: "定時封鎖", browserAccess: "瀏覽器存取權限",
                         screenTime: "螢幕使用時間", retention: "記錄與保留", appLimits: "每日 App 使用限額")
        }
    }
}
