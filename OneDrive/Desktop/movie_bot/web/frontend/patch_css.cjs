const fs = require('fs');
const file = 'C:\\Users\\atubt\\OneDrive\\Desktop\\movie_bot\\web\\frontend\\src\\index.css';
let content = fs.readFileSync(file, 'utf8');

const heroCss = `
@keyframes panZoom {
  0% { transform: scale(1.05) translate(0, 0); }
  50% { transform: scale(1.1) translate(-1%, 1%); }
  100% { transform: scale(1.05) translate(0, 0); }
}

.hero-slide {
  position: absolute;
  top: 0; left: 0; right: 0; bottom: 0;
  background-size: cover;
  background-position: center top;
  animation: panZoom 20s ease-in-out infinite alternate;
}
`;

if (!content.includes('panZoom')) {
    content += '\n' + heroCss;
    fs.writeFileSync(file, content, 'utf8');
    console.log('Added panZoom keyframes');
}
