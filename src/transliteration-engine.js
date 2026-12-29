// KRB-W10-PE Web/Cloud Component
// सबै प्लेटफर्म (Windows, Mac, Linux, Web, Android, iOS) का लागि

const KB_VERSION = "2.1.0";

class NepaliTranslitEngine {
  constructor() {
    this.map = {
      'ka': 'क', 'kha': 'ख', 'ga': 'ग', 'gha': 'घ', 'nga': 'ङ',
      'cha': 'च', 'chha': 'छ', 'ja': 'ज', 'jha': 'झ', 'nya': 'ञ',
      'ta': 'ट', 'tha': 'ठ', 'da': 'ड', 'dha': 'ढ', 'na': 'ण',
      'ta': 'त', 'tha': 'थ', 'da': 'द', 'dha': 'ध', 'na': 'न',
      'pa': 'प', 'pha': 'फ', 'ba': 'ब', 'bha': 'भ', 'ma': 'म',
      'ya': 'य', 'ra': 'र', 'la': 'ल', 'wa': 'व', 'sha': 'श',
      'sha': 'ष', 'sa': 'स', 'ha': 'ह', 'a': 'अ', 'aa': 'ा',
      'i': 'ि', 'ii': 'ी', 'u': 'ु', 'uu': 'ू', 'e': 'े',
      'ai': 'ै', 'o': 'ो', 'au': 'ौ', 'ri': 'ृ'
    };
  }

  transliterate(text) {
    let result = '';
    let i = 0;
    while (i < text.length) {
      let matched = false;
      for (let len = 3; len >= 1; len--) {
        const key = text.substring(i, i + len);
        if (this.map[key]) {
          result += this.map[key];
          i += len;
          matched = true;
          break;
        }
      }
      if (!matched) {
        result += text[i];
        i++;
      }
    }
    return result;
  }
}

module.exports = { NepaliTranslitEngine, KB_VERSION };
