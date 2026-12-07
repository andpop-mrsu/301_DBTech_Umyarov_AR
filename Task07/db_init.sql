PRAGMA foreign_keys = ON;

BEGIN IMMEDIATE;

CREATE TABLE IF NOT EXISTS specialties (
    id              INTEGER PRIMARY KEY,
    name            TEXT NOT NULL COLLATE NOCASE UNIQUE,
    description     TEXT,
    CHECK (length(trim(name)) > 0)
);

CREATE TABLE IF NOT EXISTS service_categories (
    id              INTEGER PRIMARY KEY,
    name            TEXT NOT NULL COLLATE NOCASE UNIQUE,
    description     TEXT,
    is_active       INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    CHECK (length(trim(name)) > 0)
);

CREATE TABLE IF NOT EXISTS employees (
    id                  INTEGER PRIMARY KEY,
    last_name           TEXT NOT NULL,
    first_name          TEXT NOT NULL,
    patronymic          TEXT,
    phone               TEXT,
    email               TEXT COLLATE NOCASE UNIQUE,
    hire_date           TEXT NOT NULL DEFAULT (date('now')),
    dismissal_date      TEXT,
    employment_status   TEXT NOT NULL DEFAULT 'active'
                        CHECK (employment_status IN ('active', 'dismissed')),
    commission_percent  REAL NOT NULL DEFAULT 25.0
                        CHECK (typeof(commission_percent) IN ('integer', 'real') AND commission_percent >= 0 AND commission_percent <= 100),
    notes               TEXT,
    CHECK (length(trim(last_name)) > 0),
    CHECK (length(trim(first_name)) > 0),
    CHECK (date(hire_date) IS NOT NULL),
    CHECK (dismissal_date IS NULL OR date(dismissal_date) IS NOT NULL),
    CHECK (
        (employment_status = 'active' AND dismissal_date IS NULL)
        OR
        (employment_status = 'dismissed' AND dismissal_date IS NOT NULL
         AND date(dismissal_date) >= date(hire_date))
    )
);

CREATE TABLE IF NOT EXISTS employee_specialties (
    employee_id     INTEGER NOT NULL,
    specialty_id    INTEGER NOT NULL,
    assigned_date   TEXT NOT NULL DEFAULT (date('now')),
    PRIMARY KEY (employee_id, specialty_id),
    FOREIGN KEY (employee_id) REFERENCES employees(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    FOREIGN KEY (specialty_id) REFERENCES specialties(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CHECK (date(assigned_date) IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS services (
    id                  INTEGER PRIMARY KEY,
    category_id         INTEGER NOT NULL,
    name                TEXT NOT NULL,
    duration_minutes    INTEGER NOT NULL CHECK (typeof(duration_minutes) = 'integer' AND duration_minutes > 0),
    price               REAL NOT NULL CHECK (typeof(price) IN ('integer', 'real') AND price >= 0),
    is_active           INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
    description         TEXT,
    UNIQUE (category_id, name),
    FOREIGN KEY (category_id) REFERENCES service_categories(id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CHECK (length(trim(name)) > 0)
);

CREATE TABLE IF NOT EXISTS service_specialties (
    service_id      INTEGER NOT NULL,
    specialty_id    INTEGER NOT NULL,
    PRIMARY KEY (service_id, specialty_id),
    FOREIGN KEY (service_id) REFERENCES services(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    FOREIGN KEY (specialty_id) REFERENCES specialties(id) ON UPDATE CASCADE ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS patients (
    id              INTEGER PRIMARY KEY,
    last_name       TEXT NOT NULL,
    first_name      TEXT NOT NULL,
    patronymic      TEXT,
    birth_date      TEXT,
    phone           TEXT,
    email           TEXT COLLATE NOCASE UNIQUE,
    created_at      TEXT NOT NULL DEFAULT (datetime('now')),
    notes           TEXT,
    CHECK (length(trim(last_name)) > 0),
    CHECK (length(trim(first_name)) > 0),
    CHECK (birth_date IS NULL OR date(birth_date) IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS appointments (
    id                  INTEGER PRIMARY KEY,
    patient_id          INTEGER NOT NULL,
    doctor_id           INTEGER NOT NULL,
    service_id          INTEGER NOT NULL,
    scheduled_start     TEXT NOT NULL,
    scheduled_end       TEXT NOT NULL,
    status              TEXT NOT NULL DEFAULT 'scheduled'
                        CHECK (status IN ('scheduled', 'confirmed', 'completed', 'cancelled', 'no_show')),
    created_at          TEXT NOT NULL DEFAULT (datetime('now')),
    comment             TEXT,
    FOREIGN KEY (patient_id) REFERENCES patients(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    FOREIGN KEY (doctor_id) REFERENCES employees(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    FOREIGN KEY (service_id) REFERENCES services(id) ON UPDATE CASCADE ON DELETE RESTRICT,
    CHECK (datetime(scheduled_start) IS NOT NULL),
    CHECK (datetime(scheduled_end) IS NOT NULL),
    CHECK (julianday(scheduled_end) > julianday(scheduled_start))
);

CREATE TABLE IF NOT EXISTS performed_procedures (
    id                          INTEGER PRIMARY KEY,
    appointment_id              INTEGER NOT NULL UNIQUE,
    actual_start                TEXT NOT NULL,
    actual_end                  TEXT NOT NULL,
    completed_at                TEXT NOT NULL DEFAULT (datetime('now')),
    final_price                 REAL NOT NULL CHECK (typeof(final_price) IN ('integer', 'real') AND final_price >= 0),
    commission_percent_snapshot REAL NOT NULL
                                CHECK (typeof(commission_percent_snapshot) IN ('integer', 'real') AND commission_percent_snapshot >= 0
                                       AND commission_percent_snapshot <= 100),
    result_notes                TEXT,
    FOREIGN KEY (appointment_id) REFERENCES appointments(id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CHECK (datetime(actual_start) IS NOT NULL),
    CHECK (datetime(actual_end) IS NOT NULL),
    CHECK (datetime(completed_at) IS NOT NULL),
    CHECK (julianday(actual_end) > julianday(actual_start))
);

CREATE INDEX IF NOT EXISTS idx_employees_last_name
    ON employees(last_name COLLATE NOCASE, first_name COLLATE NOCASE);

CREATE INDEX IF NOT EXISTS idx_employee_specialties_specialty
    ON employee_specialties(specialty_id, employee_id);

CREATE INDEX IF NOT EXISTS idx_services_category
    ON services(category_id, is_active);

CREATE INDEX IF NOT EXISTS idx_service_specialties_specialty
    ON service_specialties(specialty_id, service_id);

CREATE INDEX IF NOT EXISTS idx_appointments_doctor_time
    ON appointments(doctor_id, scheduled_start, scheduled_end, status);

CREATE INDEX IF NOT EXISTS idx_appointments_patient_time
    ON appointments(patient_id, scheduled_start);

CREATE INDEX IF NOT EXISTS idx_appointments_service
    ON appointments(service_id);

CREATE INDEX IF NOT EXISTS idx_performed_completed_at
    ON performed_procedures(completed_at);

CREATE TRIGGER IF NOT EXISTS trg_employees_no_delete
BEFORE DELETE ON employees
BEGIN
    SELECT RAISE(ABORT, 'Сотрудника нельзя удалять: измените employment_status на dismissed');
END;

CREATE TRIGGER IF NOT EXISTS trg_employee_dismissal_future_appointments
BEFORE UPDATE OF employment_status, dismissal_date ON employees
WHEN NEW.employment_status = 'dismissed'
 AND EXISTS (
    SELECT 1
    FROM appointments a
    WHERE a.doctor_id = OLD.id
      AND a.status IN ('scheduled', 'confirmed')
      AND julianday(a.scheduled_start) > julianday(NEW.dismissal_date || ' 23:59:59')
 )
BEGIN
    SELECT RAISE(ABORT, 'Нельзя уволить врача: сначала отмените или перенесите будущие записи');
END;

CREATE TRIGGER IF NOT EXISTS trg_appointments_validate_insert
BEFORE INSERT ON appointments
BEGIN
    SELECT CASE WHEN NEW.status = 'completed'
        THEN RAISE(ABORT, 'Сначала зарегистрируйте выполненную процедуру') END;
    SELECT CASE
        WHEN NOT EXISTS (
            SELECT 1 FROM employees e
            WHERE e.id = NEW.doctor_id AND e.employment_status = 'active'
        ) THEN RAISE(ABORT, 'Нельзя записать пациента к уволенному или отсутствующему врачу')
    END;

    SELECT CASE
        WHEN NOT EXISTS (
            SELECT 1
            FROM services s
            JOIN service_categories c ON c.id = s.category_id
            WHERE s.id = NEW.service_id AND s.is_active = 1 AND c.is_active = 1
        ) THEN RAISE(ABORT, 'Выбранная услуга или ее категория неактивна')
    END;

    SELECT CASE
        WHEN NOT EXISTS (
            SELECT 1
            FROM employee_specialties es
            JOIN service_specialties ss ON ss.specialty_id = es.specialty_id
            WHERE es.employee_id = NEW.doctor_id AND ss.service_id = NEW.service_id
        ) THEN RAISE(ABORT, 'У врача нет специальности, необходимой для выбранной услуги')
    END;

    SELECT CASE
        WHEN ABS((julianday(NEW.scheduled_end) - julianday(NEW.scheduled_start)) * 1440.0
                 - (SELECT duration_minutes FROM services WHERE id = NEW.service_id)) > 0.0001
        THEN RAISE(ABORT, 'Длительность записи должна совпадать с длительностью услуги')
    END;

    SELECT CASE
        WHEN NEW.status NOT IN ('cancelled', 'no_show')
         AND EXISTS (
            SELECT 1
            FROM appointments a
            WHERE a.doctor_id = NEW.doctor_id
              AND a.status NOT IN ('cancelled', 'no_show')
              AND julianday(a.scheduled_start) < julianday(NEW.scheduled_end)
              AND julianday(a.scheduled_end) > julianday(NEW.scheduled_start)
         ) THEN RAISE(ABORT, 'У врача уже есть запись, пересекающаяся по времени')
    END;
END;

CREATE TRIGGER IF NOT EXISTS trg_appointments_validate_update
BEFORE UPDATE OF patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status ON appointments
BEGIN
    SELECT CASE WHEN OLD.status = 'completed' AND (
        NEW.patient_id <> OLD.patient_id OR NEW.doctor_id <> OLD.doctor_id
        OR NEW.service_id <> OLD.service_id OR NEW.scheduled_start <> OLD.scheduled_start
        OR NEW.scheduled_end <> OLD.scheduled_end OR NEW.status <> OLD.status
    ) THEN RAISE(ABORT, 'Нельзя изменять данные завершенной записи') END;

    SELECT CASE WHEN OLD.status IN ('cancelled', 'no_show')
        AND NEW.status IN ('scheduled', 'confirmed') AND NOT EXISTS (
            SELECT 1 FROM employees e
            JOIN employee_specialties es ON es.employee_id = e.id
            JOIN service_specialties ss ON ss.specialty_id = es.specialty_id
            JOIN services s ON s.id = ss.service_id
            JOIN service_categories c ON c.id = s.category_id
            WHERE e.id = NEW.doctor_id AND e.employment_status = 'active'
              AND s.id = NEW.service_id AND s.is_active = 1 AND c.is_active = 1
              AND ABS((julianday(NEW.scheduled_end) - julianday(NEW.scheduled_start)) * 1440.0
                      - s.duration_minutes) <= 0.0001
        ) THEN RAISE(ABORT, 'Нельзя восстановить запись: проверьте врача, услугу и длительность') END;
    SELECT CASE
        WHEN (NEW.doctor_id <> OLD.doctor_id
           OR NEW.service_id <> OLD.service_id
           OR NEW.scheduled_start <> OLD.scheduled_start
           OR NEW.scheduled_end <> OLD.scheduled_end)
         AND NOT EXISTS (
            SELECT 1 FROM employees e
            WHERE e.id = NEW.doctor_id AND e.employment_status = 'active'
         ) THEN RAISE(ABORT, 'Нельзя назначить новую или перенести запись к уволенному врачу')
    END;

    SELECT CASE
        WHEN (NEW.doctor_id <> OLD.doctor_id OR NEW.service_id <> OLD.service_id)
         AND NOT EXISTS (
            SELECT 1
            FROM employee_specialties es
            JOIN service_specialties ss ON ss.specialty_id = es.specialty_id
            WHERE es.employee_id = NEW.doctor_id AND ss.service_id = NEW.service_id
         ) THEN RAISE(ABORT, 'У врача нет специальности, необходимой для выбранной услуги')
    END;

    SELECT CASE
        WHEN (NEW.service_id <> OLD.service_id)
         AND NOT EXISTS (
            SELECT 1
            FROM services s
            JOIN service_categories c ON c.id = s.category_id
            WHERE s.id = NEW.service_id AND s.is_active = 1 AND c.is_active = 1
         ) THEN RAISE(ABORT, 'Выбранная услуга или ее категория неактивна')
    END;

    SELECT CASE
        WHEN (NEW.doctor_id <> OLD.doctor_id OR NEW.service_id <> OLD.service_id
              OR NEW.scheduled_start <> OLD.scheduled_start OR NEW.scheduled_end <> OLD.scheduled_end)
         AND ABS((julianday(NEW.scheduled_end) - julianday(NEW.scheduled_start)) * 1440.0
                 - (SELECT duration_minutes FROM services WHERE id = NEW.service_id)) > 0.0001
        THEN RAISE(ABORT, 'Длительность записи должна совпадать с длительностью услуги')
    END;

    SELECT CASE
        WHEN NEW.status NOT IN ('cancelled', 'no_show')
         AND EXISTS (
            SELECT 1
            FROM appointments a
            WHERE a.id <> OLD.id
              AND a.doctor_id = NEW.doctor_id
              AND a.status NOT IN ('cancelled', 'no_show')
              AND julianday(a.scheduled_start) < julianday(NEW.scheduled_end)
              AND julianday(a.scheduled_end) > julianday(NEW.scheduled_start)
         ) THEN RAISE(ABORT, 'У врача уже есть запись, пересекающаяся по времени')
    END;

    SELECT CASE
        WHEN NEW.status = 'completed'
         AND NOT EXISTS (
            SELECT 1 FROM performed_procedures pp WHERE pp.appointment_id = OLD.id
         ) THEN RAISE(ABORT, 'Для завершения записи сначала внесите выполненную процедуру')
    END;

    SELECT CASE
        WHEN NEW.status IN ('cancelled', 'no_show')
         AND EXISTS (
            SELECT 1 FROM performed_procedures pp WHERE pp.appointment_id = OLD.id
         ) THEN RAISE(ABORT, 'Нельзя отменить запись: процедура уже зарегистрирована как выполненная')
    END;
END;

CREATE TRIGGER IF NOT EXISTS trg_performed_procedure_validate_insert
BEFORE INSERT ON performed_procedures
BEGIN
    SELECT CASE WHEN NOT EXISTS (
        SELECT 1 FROM appointments a JOIN employees e ON e.id = a.doctor_id
        WHERE a.id = NEW.appointment_id
          AND e.commission_percent = NEW.commission_percent_snapshot
    ) THEN RAISE(ABORT, 'Процент должен совпадать с текущей ставкой врача') END;
    SELECT CASE
        WHEN NOT EXISTS (
            SELECT 1 FROM appointments a
            WHERE a.id = NEW.appointment_id
              AND a.status IN ('scheduled', 'confirmed')
        ) THEN RAISE(ABORT, 'Процедуру можно зарегистрировать только для активной записи')
    END;
END;

CREATE TRIGGER IF NOT EXISTS trg_performed_procedure_complete_appointment
AFTER INSERT ON performed_procedures
BEGIN
    UPDATE appointments
    SET status = 'completed'
    WHERE id = NEW.appointment_id;
END;

CREATE TRIGGER IF NOT EXISTS trg_performed_procedures_no_delete
BEFORE DELETE ON performed_procedures
BEGIN
    SELECT RAISE(ABORT, 'Нельзя удалять историю выполненных процедур');
END;

CREATE TRIGGER IF NOT EXISTS trg_performed_procedures_preserve_history
BEFORE UPDATE OF appointment_id, actual_start, actual_end, completed_at,
                 final_price, commission_percent_snapshot ON performed_procedures
WHEN NEW.appointment_id <> OLD.appointment_id OR NEW.actual_start <> OLD.actual_start
  OR NEW.actual_end <> OLD.actual_end OR NEW.completed_at <> OLD.completed_at
  OR NEW.final_price <> OLD.final_price
  OR NEW.commission_percent_snapshot <> OLD.commission_percent_snapshot
BEGIN
    SELECT RAISE(ABORT, 'Нельзя изменять историю выполненной процедуры');
END;

INSERT OR IGNORE INTO specialties (name, description) VALUES
    ('Стоматолог-терапевт', 'Лечение кариеса и заболеваний зубов'),
    ('Стоматолог-хирург', 'Удаление зубов и хирургические вмешательства'),
    ('Стоматолог-ортодонт', 'Исправление прикуса и ортодонтическое лечение'),
    ('Стоматолог-имплантолог', 'Установка и сопровождение дентальных имплантов'),
    ('Стоматолог-ортопед', 'Протезирование и восстановление зубов');

INSERT OR IGNORE INTO service_categories (name, description) VALUES
    ('Терапевтическая стоматология', 'Терапевтическое лечение и профилактика'),
    ('Хирургическая стоматология', 'Хирургические стоматологические процедуры'),
    ('Имплантология', 'Установка дентальных имплантов'),
    ('Ортодонтия', 'Диагностика и коррекция прикуса'),
    ('Ортопедическая стоматология', 'Протезирование зубов');

INSERT OR IGNORE INTO employees
    (last_name, first_name, patronymic, phone, email, hire_date, commission_percent, notes)
VALUES
    ('Иванов',    'Андрей',  'Сергеевич',  '+7-900-100-00-01', 'ivanov@clinic.test',    date('2026-12-07', '-2 years'), 25.0, 'Терапевт и ортопед'),
    ('Петрова',   'Мария',   'Олеговна',   '+7-900-100-00-02', 'petrova@clinic.test',   date('2026-12-07', '-3 years'), 30.0, 'Хирург'),
    ('Сидоров',   'Павел',   'Игоревич',   '+7-900-100-00-03', 'sidorov@clinic.test',   date('2026-12-07', '-1 years'), 22.0, 'Ортодонт'),
    ('Кузнецова', 'Анна',    'Викторовна', '+7-900-100-00-04', 'kuznetsova@clinic.test',date('2026-12-07', '-2 years'), 27.0, 'Терапевт'),
    ('Смирнов',   'Дмитрий', 'Алексеевич', '+7-900-100-00-05', 'smirnov@clinic.test',   date('2026-12-07', '-4 years'), 35.0, 'Имплантолог и хирург'),
    ('Волков',    'Николай', 'Петрович',   '+7-900-100-00-06', 'volkov@clinic.test',    date('2026-12-07', '-5 years'), 28.0, 'Уволенный врач; история приемов сохранена');

INSERT OR IGNORE INTO employee_specialties (employee_id, specialty_id)
SELECT e.id, s.id FROM employees e CROSS JOIN specialties s
WHERE (e.email = 'ivanov@clinic.test' AND s.name IN ('Стоматолог-терапевт', 'Стоматолог-ортопед'))
   OR (e.email = 'petrova@clinic.test' AND s.name = 'Стоматолог-хирург')
   OR (e.email = 'sidorov@clinic.test' AND s.name = 'Стоматолог-ортодонт')
   OR (e.email = 'kuznetsova@clinic.test' AND s.name = 'Стоматолог-терапевт')
   OR (e.email = 'smirnov@clinic.test' AND s.name IN ('Стоматолог-имплантолог', 'Стоматолог-хирург'))
   OR (e.email = 'volkov@clinic.test' AND s.name = 'Стоматолог-хирург');

INSERT OR IGNORE INTO services (category_id, name, duration_minutes, price, description)
SELECT c.id, x.name, x.duration_minutes, x.price, x.description
FROM service_categories c
JOIN (
    SELECT 'Терапевтическая стоматология' AS category_name,
           'Консультация стоматолога-терапевта' AS name, 30 AS duration_minutes,
           1500.0 AS price, 'Первичная консультация терапевта' AS description
    UNION ALL SELECT 'Терапевтическая стоматология', 'Лечение кариеса', 60, 6000.0, 'Лечение кариеса'
    UNION ALL SELECT 'Терапевтическая стоматология', 'Профессиональная гигиена', 45, 4500.0, 'Профессиональная гигиена полости рта'
    UNION ALL SELECT 'Хирургическая стоматология', 'Удаление зуба', 45, 7000.0, 'Стандартное удаление зуба'
    UNION ALL SELECT 'Имплантология', 'Установка дентального импланта', 120, 45000.0, 'Установка одного импланта'
    UNION ALL SELECT 'Ортодонтия', 'Консультация ортодонта', 30, 2000.0, 'Консультация по коррекции прикуса'
    UNION ALL SELECT 'Ортодонтия', 'Установка брекет-системы', 120, 90000.0, 'Установка брекет-системы'
    UNION ALL SELECT 'Ортопедическая стоматология', 'Установка коронки', 90, 30000.0, 'Установка ортопедической коронки'
) x ON x.category_name = c.name;

INSERT OR IGNORE INTO service_specialties (service_id, specialty_id)
SELECT s.id, sp.id
FROM services s
JOIN specialties sp ON
       (s.name IN ('Консультация стоматолога-терапевта', 'Лечение кариеса', 'Профессиональная гигиена')
        AND sp.name = 'Стоматолог-терапевт')
    OR (s.name = 'Удаление зуба' AND sp.name = 'Стоматолог-хирург')
    OR (s.name = 'Установка дентального импланта'
        AND sp.name IN ('Стоматолог-имплантолог', 'Стоматолог-хирург'))
    OR (s.name IN ('Консультация ортодонта', 'Установка брекет-системы')
        AND sp.name = 'Стоматолог-ортодонт')
    OR (s.name = 'Установка коронки' AND sp.name = 'Стоматолог-ортопед');

INSERT OR IGNORE INTO patients (last_name, first_name, patronymic, birth_date, phone, email) VALUES
    ('Соколова', 'Елена',   'Игоревна',  '1995-04-12', '+7-901-200-00-01', 'sokolova@patient.test'),
    ('Морозов',  'Илья',    'Андреевич', '1988-09-23', '+7-901-200-00-02', 'morozov@patient.test'),
    ('Федорова', 'Ольга',   'Павловна',  '2001-02-08', '+7-901-200-00-03', 'fedorova@patient.test'),
    ('Никитин',  'Артем',   'Сергеевич', '1992-11-17', '+7-901-200-00-04', 'nikitin@patient.test'),
    ('Зайцева',  'Дарья',   'Романовна', '1998-06-30', '+7-901-200-00-05', 'zaitseva@patient.test'),
    ('Орлов',    'Максим',  'Денисович', '1985-01-19', '+7-901-200-00-06', 'orlov@patient.test');

INSERT INTO appointments (patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status, comment)
SELECT p.id, e.id, s.id,
       datetime('2026-12-07', '-7 days', 'start of day', '+9 hours'),
       datetime('2026-12-07', '-7 days', 'start of day', '+10 hours'),
       'scheduled', 'Тестовая запись: лечение кариеса'
FROM patients p, employees e, services s
WHERE p.email = 'sokolova@patient.test'
  AND e.email = 'ivanov@clinic.test'
  AND s.name = 'Лечение кариеса'
  AND NOT EXISTS (
      SELECT 1 FROM appointments a
      WHERE a.patient_id = p.id AND a.doctor_id = e.id AND a.service_id = s.id
        AND a.scheduled_start = datetime('2026-12-07', '-7 days', 'start of day', '+9 hours')
  );

INSERT INTO appointments (patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status, comment)
SELECT p.id, e.id, s.id,
       datetime('2026-12-07', '-7 days', 'start of day', '+11 hours'),
       datetime('2026-12-07', '-7 days', 'start of day', '+11 hours', '+45 minutes'),
       'scheduled', 'Тестовая запись: удаление зуба'
FROM patients p, employees e, services s
WHERE p.email = 'morozov@patient.test'
  AND e.email = 'petrova@clinic.test'
  AND s.name = 'Удаление зуба'
  AND NOT EXISTS (
      SELECT 1 FROM appointments a
      WHERE a.patient_id = p.id AND a.doctor_id = e.id AND a.service_id = s.id
        AND a.scheduled_start = datetime('2026-12-07', '-7 days', 'start of day', '+11 hours')
  );

INSERT INTO appointments (patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status, comment)
SELECT p.id, e.id, s.id,
       datetime('2026-12-07', '-5 days', 'start of day', '+13 hours'),
       datetime('2026-12-07', '-5 days', 'start of day', '+13 hours', '+30 minutes'),
       'scheduled', 'Тестовая запись: консультация ортодонта'
FROM patients p, employees e, services s
WHERE p.email = 'fedorova@patient.test'
  AND e.email = 'sidorov@clinic.test'
  AND s.name = 'Консультация ортодонта'
  AND NOT EXISTS (
      SELECT 1 FROM appointments a
      WHERE a.patient_id = p.id AND a.doctor_id = e.id AND a.service_id = s.id
        AND a.scheduled_start = datetime('2026-12-07', '-5 days', 'start of day', '+13 hours')
  );

INSERT INTO appointments (patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status, comment)
SELECT p.id, e.id, s.id,
       datetime('2026-12-07', '-60 days', 'start of day', '+10 hours'),
       datetime('2026-12-07', '-60 days', 'start of day', '+10 hours', '+45 minutes'),
       'scheduled', 'Историческая запись врача до увольнения'
FROM patients p, employees e, services s
WHERE p.email = 'nikitin@patient.test'
  AND e.email = 'volkov@clinic.test'
  AND s.name = 'Удаление зуба'
  AND NOT EXISTS (
      SELECT 1 FROM appointments a
      WHERE a.patient_id = p.id AND a.doctor_id = e.id AND a.service_id = s.id
        AND a.scheduled_start = datetime('2026-12-07', '-60 days', 'start of day', '+10 hours')
  );

INSERT INTO appointments (patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status, comment)
SELECT p.id, e.id, s.id,
       datetime('2026-12-07', '+2 days', 'start of day', '+11 hours'),
       datetime('2026-12-07', '+2 days', 'start of day', '+11 hours', '+45 minutes'),
       'confirmed', 'Будущая подтвержденная запись'
FROM patients p, employees e, services s
WHERE p.email = 'zaitseva@patient.test'
  AND e.email = 'ivanov@clinic.test'
  AND s.name = 'Профессиональная гигиена'
  AND NOT EXISTS (
      SELECT 1 FROM appointments a
      WHERE a.patient_id = p.id AND a.doctor_id = e.id AND a.service_id = s.id
        AND a.scheduled_start = datetime('2026-12-07', '+2 days', 'start of day', '+11 hours')
  );

INSERT INTO appointments (patient_id, doctor_id, service_id, scheduled_start, scheduled_end, status, comment)
SELECT p.id, e.id, s.id,
       datetime('2026-12-07', '+3 days', 'start of day', '+9 hours'),
       datetime('2026-12-07', '+3 days', 'start of day', '+11 hours'),
       'scheduled', 'Будущая запись на имплантацию'
FROM patients p, employees e, services s
WHERE p.email = 'orlov@patient.test'
  AND e.email = 'smirnov@clinic.test'
  AND s.name = 'Установка дентального импланта'
  AND NOT EXISTS (
      SELECT 1 FROM appointments a
      WHERE a.patient_id = p.id AND a.doctor_id = e.id AND a.service_id = s.id
        AND a.scheduled_start = datetime('2026-12-07', '+3 days', 'start of day', '+9 hours')
  );

INSERT OR IGNORE INTO performed_procedures
    (appointment_id, actual_start, actual_end, completed_at,
     final_price, commission_percent_snapshot, result_notes)
SELECT a.id,
       datetime(a.scheduled_start, '+5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       s.price,
       e.commission_percent,
       'Тестовая выполненная процедура'
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN employees e ON e.id = a.doctor_id
JOIN services s ON s.id = a.service_id
WHERE p.email = 'sokolova@patient.test'
  AND e.email = 'ivanov@clinic.test'
  AND s.name = 'Лечение кариеса'
  AND date(a.scheduled_start) = date('2026-12-07', '-7 days')
  AND NOT EXISTS (SELECT 1 FROM performed_procedures pp WHERE pp.appointment_id = a.id);

INSERT OR IGNORE INTO performed_procedures
    (appointment_id, actual_start, actual_end, completed_at,
     final_price, commission_percent_snapshot, result_notes)
SELECT a.id,
       datetime(a.scheduled_start, '+5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       s.price,
       e.commission_percent,
       'Тестовая выполненная процедура'
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN employees e ON e.id = a.doctor_id
JOIN services s ON s.id = a.service_id
WHERE p.email = 'morozov@patient.test'
  AND e.email = 'petrova@clinic.test'
  AND s.name = 'Удаление зуба'
  AND date(a.scheduled_start) = date('2026-12-07', '-7 days')
  AND NOT EXISTS (SELECT 1 FROM performed_procedures pp WHERE pp.appointment_id = a.id);

INSERT OR IGNORE INTO performed_procedures
    (appointment_id, actual_start, actual_end, completed_at,
     final_price, commission_percent_snapshot, result_notes)
SELECT a.id,
       datetime(a.scheduled_start, '+5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       s.price,
       e.commission_percent,
       'Тестовая выполненная процедура'
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN employees e ON e.id = a.doctor_id
JOIN services s ON s.id = a.service_id
WHERE p.email = 'fedorova@patient.test'
  AND e.email = 'sidorov@clinic.test'
  AND s.name = 'Консультация ортодонта'
  AND date(a.scheduled_start) = date('2026-12-07', '-5 days')
  AND NOT EXISTS (SELECT 1 FROM performed_procedures pp WHERE pp.appointment_id = a.id);

INSERT OR IGNORE INTO performed_procedures
    (appointment_id, actual_start, actual_end, completed_at,
     final_price, commission_percent_snapshot, result_notes)
SELECT a.id,
       datetime(a.scheduled_start, '+5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       datetime(a.scheduled_end, '-5 minutes'),
       s.price,
       e.commission_percent,
       'Историческая процедура: выполнена до увольнения врача'
FROM appointments a
JOIN patients p ON p.id = a.patient_id
JOIN employees e ON e.id = a.doctor_id
JOIN services s ON s.id = a.service_id
WHERE p.email = 'nikitin@patient.test'
  AND e.email = 'volkov@clinic.test'
  AND s.name = 'Удаление зуба'
  AND date(a.scheduled_start) = date('2026-12-07', '-60 days')
  AND NOT EXISTS (SELECT 1 FROM performed_procedures pp WHERE pp.appointment_id = a.id);

UPDATE employees
SET employment_status = 'dismissed',
    dismissal_date = date('2026-12-07', '-30 days')
WHERE email = 'volkov@clinic.test'
  AND employment_status = 'active';

CREATE VIEW IF NOT EXISTS v_completed_procedure_details AS
SELECT
    pp.id AS procedure_id,
    a.id AS appointment_id,
    pp.completed_at,
    pp.actual_start,
    pp.actual_end,
    p.id AS patient_id,
    p.last_name || ' ' || p.first_name || COALESCE(' ' || p.patronymic, '') AS patient_name,
    e.id AS employee_id,
    e.last_name || ' ' || e.first_name || COALESCE(' ' || e.patronymic, '') AS doctor_name,
    e.employment_status,
    sc.name AS service_category,
    s.name AS service_name,
    pp.final_price,
    pp.commission_percent_snapshot,
    ROUND(pp.final_price * pp.commission_percent_snapshot / 100.0, 2) AS doctor_commission
FROM performed_procedures pp
JOIN appointments a ON a.id = pp.appointment_id
JOIN patients p ON p.id = a.patient_id
JOIN employees e ON e.id = a.doctor_id
JOIN services s ON s.id = a.service_id
JOIN service_categories sc ON sc.id = s.category_id;

CREATE VIEW IF NOT EXISTS v_doctor_statistics AS
SELECT
    e.id AS employee_id,
    e.last_name,
    e.first_name,
    e.patronymic,
    e.employment_status,
    e.commission_percent AS current_commission_percent,
    COUNT(pp.id) AS completed_procedures_count,
    ROUND(COALESCE(SUM(pp.final_price), 0), 2) AS total_revenue,
    ROUND(COALESCE(SUM(pp.final_price * pp.commission_percent_snapshot / 100.0), 0), 2)
        AS total_commission
FROM employees e
LEFT JOIN appointments a ON a.doctor_id = e.id
LEFT JOIN performed_procedures pp ON pp.appointment_id = a.id
GROUP BY e.id;

CREATE VIEW IF NOT EXISTS v_service_statistics AS
SELECT
    s.id AS service_id,
    sc.name AS category_name,
    s.name AS service_name,
    s.duration_minutes,
    s.price AS current_price,
    COUNT(pp.id) AS completed_count,
    ROUND(COALESCE(SUM(pp.final_price), 0), 2) AS total_revenue
FROM services s
JOIN service_categories sc ON sc.id = s.category_id
LEFT JOIN appointments a ON a.service_id = s.id
LEFT JOIN performed_procedures pp ON pp.appointment_id = a.id
GROUP BY s.id;

CREATE VIEW IF NOT EXISTS v_monthly_statistics AS
SELECT
    strftime('%Y-%m', pp.completed_at) AS month,
    COUNT(pp.id) AS completed_count,
    ROUND(SUM(pp.final_price), 2) AS total_revenue,
    ROUND(SUM(pp.final_price * pp.commission_percent_snapshot / 100.0), 2)
        AS total_doctor_commission
FROM performed_procedures pp
GROUP BY strftime('%Y-%m', pp.completed_at);

CREATE VIEW IF NOT EXISTS v_doctor_daily_salary AS
SELECT
    employee_id,
    doctor_name,
    date(completed_at) AS salary_date,
    COUNT(*) AS procedures_count,
    SUM(final_price) AS service_revenue,
    SUM(final_price * commission_percent_snapshot / 100.0) AS salary_amount
FROM v_completed_procedure_details
GROUP BY employee_id, doctor_name, date(completed_at);

COMMIT;
