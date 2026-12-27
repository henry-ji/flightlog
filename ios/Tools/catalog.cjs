// Regenerate only the public airport and carrier tables when their desktop definitions change.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const read = name => fs.readFileSync(path.join(__dirname, '../../js', name), 'utf8');
const airports = vm.runInNewContext(read('airports.js') + '\nAIRPORTS');
const airlines = vm.runInNewContext(read('data.js').split('const FALLBACK_COLORS')[0] + '\nAIRLINES');
if (!airports.PEK || !airlines.CA) throw new Error('Missing catalog');
fs.writeFileSync(path.join(__dirname, '../FlightLog/Catalog.json'), JSON.stringify({ airports, airlines }, null, 2) + '\n');
