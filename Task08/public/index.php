<?php
declare(strict_types=1);
session_start();
$db = new PDO('sqlite:' . dirname(__DIR__) . '/data/clinic.sqlite');
$db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
$db->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
$db->exec('PRAGMA foreign_keys = ON');
$db->exec('PRAGMA busy_timeout = 5000');
$_SESSION['csrf'] ??= bin2hex(random_bytes(32));
function q(string $sql, array $args = []): PDOStatement {
    global $db;
    $s = $db->prepare($sql);
    $s->execute($args);
    return $s;
}
function h(mixed $v): string { return htmlspecialchars((string)$v, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8'); }
function linkTo(string $page, array $args = []): string { return 'index.php?' . http_build_query(['page' => $page] + $args); }
function go(string $page, array $args = []): never { header('Location: ' . linkTo($page, $args), true, 303); exit; }
function value(string $key): string { return trim((string)($_POST[$key] ?? '')); }
function optional(string $key): ?string { $v = value($key); return $v === '' ? null : $v; }
function need(bool $ok, string $message): void { if (!$ok) throw new RuntimeException($message); }
function dateValue(string $key, string $format): string {
    $v = value($key);
    $d = DateTimeImmutable::createFromFormat('!' . $format, $v);
    need($d !== false && $d->format($format) === $v, 'Некорректная дата или время.');
    return $v;
}
function stamp(string $key): string { return str_replace('T', ' ', dateValue($key, 'Y-m-d\TH:i')) . ':00'; }
function formDateTime(?string $v): string { return $v === null ? '' : str_replace(' ', 'T', substr($v, 0, 16)); }
function amount(string $key, float $max = PHP_FLOAT_MAX): string {
    $v = value($key);
    need(is_numeric($v) && is_finite((float)$v) && (float)$v >= 0 && (float)$v <= $max, 'Некорректное числовое значение.');
    return $v;
}
function fullName(array $r): string { return trim($r['last_name'] . ' ' . $r['first_name'] . ' ' . ($r['patronymic'] ?? '')); }
$days = [1=>'Понедельник',2=>'Вторник',3=>'Среда',4=>'Четверг',5=>'Пятница',6=>'Суббота',7=>'Воскресенье'];
$page = (string)($_GET['page'] ?? 'doctors');
$allowed = ['doctors','doctor_form','doctor_delete','schedule','schedule_form','schedule_delete','procedures','procedure_form','procedure_delete'];
if (!in_array($page, $allowed, true)) { http_response_code(404); exit('Страница не найдена'); }
$doctorId = (int)($_GET['doctor'] ?? 0);
$id = (int)($_GET['id'] ?? 0);
$doctor = $doctorId ? q('SELECT * FROM employees WHERE id=?', [$doctorId])->fetch() : null;
$doctorRequired = !in_array($page, ['doctors','doctor_form'], true) || $doctorId !== 0;
if ($doctorRequired && !$doctor) { http_response_code(404); exit('Врач не найден'); }
$row = null;
if ($id && in_array($page, ['schedule_form','schedule_delete'], true)) {
    $row = q('SELECT * FROM doctor_schedule WHERE id=? AND doctor_id=?', [$id,$doctorId])->fetch();
} elseif ($id && in_array($page, ['procedure_form','procedure_delete'], true)) {
    $row = q('SELECT pp.*, a.service_id, a.patient_id, s.name AS service_name FROM performed_procedures pp JOIN appointments a ON a.id=pp.appointment_id JOIN services s ON s.id=a.service_id WHERE pp.id=? AND a.doctor_id=?', [$id,$doctorId])->fetch();
}
if (($id && !$row) || (in_array($page,['schedule_delete','procedure_delete'],true) && !$row)) { http_response_code(404); exit('Запись не найдена'); }
$error = '';
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    try {
        need(hash_equals($_SESSION['csrf'], (string)($_POST['csrf'] ?? '')), 'Повторно откройте форму.');
        $db->beginTransaction();
        switch ($page) {
            case 'doctor_form':
                need(value('last_name') !== '' && value('first_name') !== '', 'Укажите фамилию и имя.');
                $email = optional('email');
                need($email === null || filter_var($email, FILTER_VALIDATE_EMAIL) !== false, 'Некорректный email.');
                $fields = [value('last_name'),value('first_name'),optional('patronymic'),optional('phone'),$email,dateValue('hire_date','Y-m-d'),amount('commission_percent',100),optional('notes')];
                $spec = $_POST['specialties'] ?? [];
                need(is_array($spec) && count($spec)>0, 'Выберите хотя бы одну специализацию.');
                if ($doctorId) {
                    q('UPDATE employees SET last_name=?,first_name=?,patronymic=?,phone=?,email=?,hire_date=?,commission_percent=?,notes=? WHERE id=?', [...$fields,$doctorId]);
                    q('DELETE FROM employee_specialties WHERE employee_id=?',[$doctorId]);
                } else {
                    q('INSERT INTO employees(last_name,first_name,patronymic,phone,email,hire_date,commission_percent,notes) VALUES(?,?,?,?,?,?,?,?)',$fields);
                    $doctorId = (int)$db->lastInsertId();
                }
                foreach (array_unique($spec) as $s) q('INSERT INTO employee_specialties(employee_id,specialty_id) VALUES(?,?)',[$doctorId,(int)$s]);
                $target='doctors'; $params=[]; break;
            case 'doctor_delete':
                need($doctor['employment_status']==='active','Врач уже уволен.');
                $date=dateValue('dismissal_date','Y-m-d');
                need($date>= $doctor['hire_date'] && $date<=date('Y-m-d'),'Дата увольнения должна быть между датой приёма и сегодняшним днём.');
                q("UPDATE appointments SET status='cancelled' WHERE doctor_id=? AND status IN ('scheduled','confirmed') AND julianday(scheduled_start)>julianday(? || ' 23:59:59')",[$doctorId,$date]);
                q("UPDATE employees SET employment_status='dismissed',dismissal_date=? WHERE id=?",[$date,$doctorId]);
                $target='doctors'; $params=[]; break;
            case 'schedule_form':
                need($doctor['employment_status']==='active','Нельзя менять график уволенного врача.');
                $day=(int)value('weekday'); need(isset($days[$day]),'Выберите день недели.');
                $start=dateValue('start_time','H:i'); $end=dateValue('end_time','H:i');
                need($start<$end,'Начало должно быть раньше окончания.');
                if ($id) q('UPDATE doctor_schedule SET weekday=?,start_time=?,end_time=? WHERE id=? AND doctor_id=?',[$day,$start,$end,$id,$doctorId]);
                else q('INSERT INTO doctor_schedule(weekday,start_time,end_time,doctor_id) VALUES(?,?,?,?)',[$day,$start,$end,$doctorId]);
                $target='schedule'; $params=['doctor'=>$doctorId]; break;
            case 'schedule_delete':
                need($doctor['employment_status']==='active','Нельзя менять график уволенного врача.');
                q('DELETE FROM doctor_schedule WHERE id=? AND doctor_id=?',[$id,$doctorId]);
                $target='schedule'; $params=['doctor'=>$doctorId]; break;
            case 'procedure_form':
                $start=stamp('actual_start'); $end=stamp('actual_end'); $price=amount('final_price');
                need($start<$end,'Начало должно быть раньше окончания.');
                if ($id) {
                    q('UPDATE performed_procedures SET actual_start=?,actual_end=?,completed_at=?,final_price=?,result_notes=? WHERE id=?',[$start,$end,$end,$price,optional('result_notes'),$id]);
                } else {
                    need($doctor['employment_status']==='active','Нельзя добавлять процедуры уволенному врачу.');
                    $appointment=(int)value('appointment_id');
                    if ($appointment) {
                        $a=q("SELECT id FROM appointments WHERE id=? AND doctor_id=? AND status IN ('scheduled','confirmed')",[$appointment,$doctorId])->fetch();
                        need((bool)$a,'Запись на приём не найдена.');
                    } else {
                        $patient=(int)value('patient_id'); $service=(int)value('service_id');
                        $s=q('SELECT duration_minutes FROM services WHERE id=?',[$service])->fetch();
                        need($patient>0 && (bool)$s,'Выберите пациента и услугу.');
                        $scheduledEnd=(new DateTimeImmutable($start))->modify('+' . (int)$s['duration_minutes'] . ' minutes')->format('Y-m-d H:i:s');
                        q('INSERT INTO appointments(patient_id,doctor_id,service_id,scheduled_start,scheduled_end) VALUES(?,?,?,?,?)',[$patient,$doctorId,$service,$start,$scheduledEnd]);
                        $appointment=(int)$db->lastInsertId();
                    }
                    q('INSERT INTO performed_procedures(appointment_id,actual_start,actual_end,completed_at,final_price,commission_percent_snapshot,result_notes) VALUES(?,?,?,?,?,?,?)',[$appointment,$start,$end,$end,$price,$doctor['commission_percent'],optional('result_notes')]);
                }
                $target='procedures'; $params=['doctor'=>$doctorId]; break;
            case 'procedure_delete':
                q('DELETE FROM performed_procedures WHERE id=?',[$id]);
                $target='procedures'; $params=['doctor'=>$doctorId]; break;
            default: throw new RuntimeException('Недопустимая операция.');
        }
        $db->commit();
        $_SESSION['notice']='Изменения сохранены.';
        go($target,$params);
    } catch (Throwable $e) {
        if ($db->inTransaction()) $db->rollBack();
        $error=$e->getMessage();
        http_response_code(422);
    }
}
$notice=$_SESSION['notice'] ?? ''; unset($_SESSION['notice']);
$doctors=$specialties=$selected=$schedule=$procedures=$patients=$services=$appointments=[];
if ($page==='doctors') $doctors=q("SELECT e.*, (SELECT group_concat(s.name, ', ') FROM employee_specialties es JOIN specialties s ON s.id=es.specialty_id WHERE es.employee_id=e.id) AS specialties FROM employees e ORDER BY last_name,first_name,patronymic,id")->fetchAll();
if ($page==='doctor_form') {
    $specialties=q('SELECT * FROM specialties ORDER BY name')->fetchAll();
    $selected=$doctorId ? q('SELECT specialty_id FROM employee_specialties WHERE employee_id=?',[$doctorId])->fetchAll(PDO::FETCH_COLUMN) : [];
}
if ($page==='schedule') $schedule=q('SELECT * FROM doctor_schedule WHERE doctor_id=? ORDER BY weekday,start_time',[$doctorId])->fetchAll();
if ($page==='procedures') $procedures=q('SELECT * FROM v_completed_procedure_details WHERE employee_id=? ORDER BY completed_at DESC,procedure_id DESC',[$doctorId])->fetchAll();
if ($page==='procedure_form' && !$id) {
    $patients=q('SELECT * FROM patients ORDER BY last_name,first_name')->fetchAll();
    $services=q('SELECT DISTINCT s.* FROM services s JOIN service_categories c ON c.id=s.category_id JOIN service_specialties ss ON ss.service_id=s.id JOIN employee_specialties es ON es.specialty_id=ss.specialty_id WHERE es.employee_id=? AND s.is_active=1 AND c.is_active=1 ORDER BY s.name',[$doctorId])->fetchAll();
    $appointments=q("SELECT a.id,a.scheduled_start,s.name,p.last_name,p.first_name FROM appointments a JOIN services s ON s.id=a.service_id JOIN patients p ON p.id=a.patient_id WHERE a.doctor_id=? AND a.status IN ('scheduled','confirmed') ORDER BY a.scheduled_start",[$doctorId])->fetchAll();
}
function field(string $key, mixed $default=''): mixed { return $_POST[$key] ?? $default; }
$titles=['doctors'=>'Врачи клиники','doctor_form'=>$doctorId?'Редактирование врача':'Добавление врача','doctor_delete'=>'Удаление врача','schedule'=>'График работы','schedule_form'=>$id?'Редактирование графика':'Добавление часов работы','schedule_delete'=>'Удаление часов работы','procedures'=>'Оказанные услуги','procedure_form'=>$id?'Редактирование услуги':'Добавление оказанной услуги','procedure_delete'=>'Удаление оказанной услуги'];
?>
<!DOCTYPE html>
<html lang="ru">
<head><meta charset="UTF-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title><?= h($titles[$page]) ?></title><link rel="stylesheet" href="style.css"></head>
<body><main>
<a class="home" href="index.php">Стоматологическая клиника</a>
<h1><?= h($titles[$page]) ?></h1>
<?php if ($doctor && $page!=='doctor_form'): ?><p class="subtitle"><?= h(fullName($doctor)) ?><?= $doctor['employment_status']==='dismissed'?' (уволен)':'' ?></p><?php endif; ?>
<?php if ($error): ?><p role="alert" class="error"><?= h($error) ?></p><?php endif; ?>
<?php if ($notice): ?><p class="notice"><?= h($notice) ?></p><?php endif; ?>
<?php if ($page==='doctors'): ?>
<div class="scroll"><table><thead><tr><th>ФИО</th><th>Специализация</th><th>Статус</th><th>Действия</th></tr></thead><tbody>
<?php foreach ($doctors as $d): ?>
<tr><td><?= h(fullName($d)) ?></td><td><?= h($d['specialties'] ?? '—') ?></td><td><?= $d['employment_status']==='active'?'Работает':'Уволен' ?></td><td class="actions">
<a href="<?= h(linkTo('doctor_form',['doctor'=>$d['id']])) ?>">Редактировать</a>
<?php if ($d['employment_status']==='active'): ?><a class="danger" href="<?= h(linkTo('doctor_delete',['doctor'=>$d['id']])) ?>">Удалить</a><?php endif; ?>
<a href="<?= h(linkTo('schedule',['doctor'=>$d['id']])) ?>">График</a><a href="<?= h(linkTo('procedures',['doctor'=>$d['id']])) ?>">Оказанные услуги</a></td></tr>
<?php endforeach; ?></tbody></table></div>
<p><a class="button" href="<?= h(linkTo('doctor_form')) ?>">Добавить</a></p>
<?php elseif ($page==='schedule'): ?>
<table><thead><tr><th>День недели</th><th>Начало</th><th>Окончание</th><th>Действия</th></tr></thead><tbody>
<?php foreach ($schedule as $r): ?><tr><td><?= h($days[$r['weekday']]) ?></td><td><?= h($r['start_time']) ?></td><td><?= h($r['end_time']) ?></td><td class="actions"><?php if ($doctor['employment_status']==='active'): ?><a href="<?= h(linkTo('schedule_form',['doctor'=>$doctorId,'id'=>$r['id']])) ?>">Редактировать</a><a class="danger" href="<?= h(linkTo('schedule_delete',['doctor'=>$doctorId,'id'=>$r['id']])) ?>">Удалить</a><?php endif; ?></td></tr><?php endforeach; ?>
<?php if (!$schedule): ?><tr><td colspan="4">График пока не задан.</td></tr><?php endif; ?></tbody></table>
<?php if ($doctor['employment_status']==='active'): ?><p><a class="button" href="<?= h(linkTo('schedule_form',['doctor'=>$doctorId])) ?>">Добавить</a></p><?php endif; ?>
<p><a href="index.php">К списку врачей</a></p>
<?php elseif ($page==='procedures'): ?>
<div class="scroll"><table><thead><tr><th>Услуга</th><th>Пациент</th><th>Дата и время</th><th>Стоимость, руб.</th><th>Действия</th></tr></thead><tbody>
<?php foreach ($procedures as $r): ?><tr><td><?= h($r['service_name']) ?></td><td><?= h($r['patient_name']) ?></td><td><?= h($r['completed_at']) ?></td><td><?= h(number_format((float)$r['final_price'],2,',',' ')) ?></td><td class="actions"><a href="<?= h(linkTo('procedure_form',['doctor'=>$doctorId,'id'=>$r['procedure_id']])) ?>">Редактировать</a><a class="danger" href="<?= h(linkTo('procedure_delete',['doctor'=>$doctorId,'id'=>$r['procedure_id']])) ?>">Удалить</a></td></tr><?php endforeach; ?>
<?php if (!$procedures): ?><tr><td colspan="5">Оказанных услуг пока нет.</td></tr><?php endif; ?></tbody></table></div>
<?php if ($doctor['employment_status']==='active'): ?><p><a class="button" href="<?= h(linkTo('procedure_form',['doctor'=>$doctorId])) ?>">Добавить</a></p><?php endif; ?>
<p><a href="index.php">К списку врачей</a></p>
<?php else: ?>
<form method="post"><input type="hidden" name="csrf" value="<?= h($_SESSION['csrf']) ?>">
<?php if ($page==='doctor_form'): ?>
<?php foreach (['last_name'=>'Фамилия','first_name'=>'Имя','patronymic'=>'Отчество','phone'=>'Телефон','email'=>'Email'] as $k=>$label): ?><label><?= h($label) ?><input name="<?= h($k) ?>" type="<?= $k==='email'?'email':($k==='phone'?'tel':'text') ?>" value="<?= h(field($k,$doctor[$k] ?? '')) ?>" <?= in_array($k,['last_name','first_name'],true)?'required':'' ?>></label><?php endforeach; ?>
<label>Дата приёма<input type="date" name="hire_date" required value="<?= h(field('hire_date',$doctor['hire_date'] ?? date('Y-m-d'))) ?>"></label>
<label>Процент от услуг<input type="number" name="commission_percent" min="0" max="100" step="0.01" required value="<?= h(field('commission_percent',$doctor['commission_percent'] ?? 25)) ?>"></label>
<fieldset><legend>Специализации</legend><?php foreach ($specialties as $s): ?><label class="check"><input type="checkbox" name="specialties[]" value="<?= h($s['id']) ?>" <?= in_array($s['id'],(array)field('specialties',$selected))?'checked':'' ?>><?= h($s['name']) ?></label><?php endforeach; ?></fieldset>
<label>Примечание<textarea name="notes"><?= h(field('notes',$doctor['notes'] ?? '')) ?></textarea></label>
<?php elseif ($page==='doctor_delete'): ?>
<p>Уволить врача <?= h(fullName($doctor)) ?>? История работы сохранится. Записи после даты увольнения будут отменены.</p><label>Дата увольнения<input type="date" name="dismissal_date" required value="<?= h(field('dismissal_date',date('Y-m-d'))) ?>"></label>
<?php elseif ($page==='schedule_form'): ?>
<label>День недели<select name="weekday" required><?php foreach ($days as $k=>$v): ?><option value="<?= h($k) ?>" <?= (int)field('weekday',$row['weekday'] ?? 1)===$k?'selected':'' ?>><?= h($v) ?></option><?php endforeach; ?></select></label>
<label>Начало<input type="time" name="start_time" required value="<?= h(field('start_time',$row['start_time'] ?? '09:00')) ?>"></label>
<label>Окончание<input type="time" name="end_time" required value="<?= h(field('end_time',$row['end_time'] ?? '18:00')) ?>"></label>
<?php elseif ($page==='schedule_delete'): ?>
<p>Удалить часы работы: <?= h($days[$row['weekday']]) ?>, <?= h($row['start_time']) ?>–<?= h($row['end_time']) ?>?</p>
<?php elseif ($page==='procedure_form'): ?>
<?php if ($id): ?><p>Услуга: <strong><?= h($row['service_name']) ?></strong>. Связанный приём и историческая ставка врача не изменяются.</p>
<?php else: ?>
<label>Запись на приём<select name="appointment_id"><option value="0">Создать новую запись</option><?php foreach ($appointments as $a): ?><option value="<?= h($a['id']) ?>" <?= (int)field('appointment_id',0)===(int)$a['id']?'selected':'' ?>><?= h($a['scheduled_start'].' — '.$a['last_name'].' '.$a['first_name'].' — '.$a['name']) ?></option><?php endforeach; ?></select></label>
<p class="hint">Если выбрана существующая запись, поля пациента и услуги ниже не используются.</p>
<label>Пациент<select name="patient_id"><option value="0">Выберите пациента</option><?php foreach ($patients as $p): ?><option value="<?= h($p['id']) ?>" <?= (int)field('patient_id',0)===(int)$p['id']?'selected':'' ?>><?= h(fullName($p)) ?></option><?php endforeach; ?></select></label>
<label>Услуга<select name="service_id"><option value="0">Выберите услугу</option><?php foreach ($services as $s): ?><option value="<?= h($s['id']) ?>" <?= (int)field('service_id',0)===(int)$s['id']?'selected':'' ?>><?= h($s['name'].' — '.$s['price'].' руб.') ?></option><?php endforeach; ?></select></label>
<?php endif; ?>
<label>Фактическое начало<input type="datetime-local" name="actual_start" required value="<?= h(field('actual_start',formDateTime($row['actual_start'] ?? null))) ?>"></label>
<label>Фактическое окончание<input type="datetime-local" name="actual_end" required value="<?= h(field('actual_end',formDateTime($row['actual_end'] ?? null))) ?>"></label>
<label>Итоговая стоимость, руб.<input type="number" name="final_price" min="0" step="0.01" required value="<?= h(field('final_price',$row['final_price'] ?? '')) ?>"></label>
<label>Примечание<textarea name="result_notes"><?= h(field('result_notes',$row['result_notes'] ?? '')) ?></textarea></label>
<?php elseif ($page==='procedure_delete'): ?>
<p>Удалить оказанную услугу «<?= h($row['service_name']) ?>» от <?= h($row['completed_at']) ?>? Запись о коррекции сохранится в журнале; приём <?= $doctor['employment_status']==='dismissed'?'будет отменён':'снова станет подтверждённым' ?>.</p>
<?php endif; ?>
<?php $delete=str_ends_with($page,'_delete'); $back=str_starts_with($page,'schedule')?'schedule':(str_starts_with($page,'procedure')?'procedures':'doctors'); ?>
<div class="actions"><button class="<?= $delete?'danger-button':'' ?>" type="submit"><?= $delete?'Удалить':'Сохранить' ?></button><a href="<?= h(linkTo($back,$back==='doctors'?[]:['doctor'=>$doctorId])) ?>">Отмена</a></div>
</form>
<?php endif; ?>
</main></body></html>
