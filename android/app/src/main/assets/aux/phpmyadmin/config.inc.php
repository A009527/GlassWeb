<?php
declare(strict_types=1);

$cfg['blowfish_secret'] = 'UXXbVpheStDINuRPnjO2iEnBVHMgzupv';

$i = 0;
$i++;
$cfg['Servers'][$i]['host'] = getenv('GLASSWEB_DB_HOST') ?: '127.0.0.1';
$cfg['Servers'][$i]['port'] = getenv('GLASSWEB_DB_PORT') ?: '3306';
$cfg['Servers'][$i]['auth_type'] = 'cookie';
$cfg['Servers'][$i]['compress'] = false;
$cfg['Servers'][$i]['AllowNoPassword'] = false;

$cfg['TempDir'] = ROOT_PATH . 'tmp/';
$cfg['UploadDir'] = '';
$cfg['SaveDir'] = '';
