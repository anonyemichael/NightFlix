const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\App.jsx';
let content = fs.readFileSync(file, 'utf8');

content = content.replace('import React\nimport { VideoPlayer } from "./VideoPlayer";, { useState, useEffect, useRef, useMemo } from \'react\';', 
'import React, { useState, useEffect, useRef, useMemo } from \'react\';\nimport { VideoPlayer } from "./VideoPlayer";');

fs.writeFileSync(file, content, 'utf8');
console.log('Fixed import');
