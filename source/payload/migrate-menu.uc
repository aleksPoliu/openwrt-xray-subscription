import { readfile } from 'fs';

let menu = json(readfile(ARGV[0]));
if (type(menu) != 'object')
    die('Invalid legacy LuCI menu');

// Retain the separate XHTTP editor; the current package owns the subscription route.
delete menu['admin/services/xray-subscription'];
printf('%J\n', menu);
