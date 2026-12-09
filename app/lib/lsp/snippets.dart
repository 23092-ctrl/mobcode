/// Built-in snippets per language plugin id (LSP snippet syntax: `${1:name}`,
/// `$0` final cursor). The cursor lands on the first placeholder.
class Snippet {
  final String prefix;
  final String body;
  final String description;
  const Snippet(this.prefix, this.body, this.description);
}

const _c = <Snippet>[
  Snippet('main', 'int main(void) {\n\t\$0\n\treturn 0;\n}', 'fonction main'),
  Snippet('for', 'for (int \${1:i} = 0; \$1 < \${2:n}; \$1++) {\n\t\$0\n}', 'boucle for'),
  Snippet('while', 'while (\${1:condition}) {\n\t\$0\n}', 'boucle while'),
  Snippet('if', 'if (\${1:condition}) {\n\t\$0\n}', 'condition if'),
  Snippet('ifelse', 'if (\${1:condition}) {\n\t\$2\n} else {\n\t\$0\n}', 'if / else'),
  Snippet('switch', 'switch (\${1:value}) {\ncase \${2:0}:\n\t\$0\n\tbreak;\ndefault:\n\tbreak;\n}', 'switch'),
  Snippet('struct', 'struct \${1:Name} {\n\t\$0\n};', 'structure'),
  Snippet('printf', 'printf("\${1:%d}\\\\n", \${2:value});', 'printf'),
  Snippet('include', '#include <\${1:stdio.h}>', '#include'),
];

const _cpp = <Snippet>[
  Snippet('main', 'int main() {\n\t\$0\n\treturn 0;\n}', 'fonction main'),
  Snippet('for', 'for (int \${1:i} = 0; \$1 < \${2:n}; ++\$1) {\n\t\$0\n}', 'boucle for'),
  Snippet('forr', 'for (const auto& \${1:item} : \${2:items}) {\n\t\$0\n}', 'for sur une plage'),
  Snippet('if', 'if (\${1:condition}) {\n\t\$0\n}', 'condition if'),
  Snippet('while', 'while (\${1:condition}) {\n\t\$0\n}', 'boucle while'),
  Snippet('class', 'class \${1:Name} {\npublic:\n\t\$1();\n\t~\$1();\n\nprivate:\n\t\$0\n};', 'classe'),
  Snippet('struct', 'struct \${1:Name} {\n\t\$0\n};', 'structure'),
  Snippet('cout', 'std::cout << \${1:value} << std::endl;', 'afficher'),
  Snippet('cin', 'std::cin >> \${1:value};', 'lire'),
  Snippet('vector', 'std::vector<\${1:int}> \${2:v};', 'std::vector'),
  Snippet('try', 'try {\n\t\$1\n} catch (const std::exception& e) {\n\t\$0\n}', 'try / catch'),
  Snippet('include', '#include <\${1:iostream}>', '#include'),
  Snippet('lambda', '[\${1:&}](\${2}) {\n\t\$0\n}', 'lambda'),
];

const _python = <Snippet>[
  Snippet('def', 'def \${1:name}(\${2}):\n\t\$0', 'fonction'),
  Snippet('class', 'class \${1:Name}:\n\tdef __init__(self\${2}):\n\t\t\$0', 'classe'),
  Snippet('if', 'if \${1:condition}:\n\t\$0', 'condition'),
  Snippet('for', 'for \${1:item} in \${2:items}:\n\t\$0', 'boucle for'),
  Snippet('while', 'while \${1:condition}:\n\t\$0', 'boucle while'),
  Snippet('try', 'try:\n\t\$1\nexcept \${2:Exception} as e:\n\t\$0', 'try / except'),
  Snippet('with', 'with \${1:open(path)} as \${2:f}:\n\t\$0', 'with'),
  Snippet('main', 'def main() -> None:\n\t\$0\n\n\nif __name__ == "__main__":\n\tmain()', 'point d\'entrée'),
  Snippet('lc', '[\${1:x} for \${2:x} in \${3:items}]', 'liste en compréhension'),
  Snippet('print', 'print(\${1})', 'print'),
];

const _js = <Snippet>[
  Snippet('function', 'function \${1:name}(\${2}) {\n\t\$0\n}', 'fonction'),
  Snippet('af', '(\${1}) => {\n\t\$0\n}', 'fonction fléchée'),
  Snippet('const', 'const \${1:name} = \${0};', 'constante'),
  Snippet('if', 'if (\${1:condition}) {\n\t\$0\n}', 'condition'),
  Snippet('for', 'for (let \${1:i} = 0; \$1 < \${2:n}; \$1++) {\n\t\$0\n}', 'boucle for'),
  Snippet('forof', 'for (const \${1:item} of \${2:items}) {\n\t\$0\n}', 'for…of'),
  Snippet('class', 'class \${1:Name} {\n\tconstructor(\${2}) {\n\t\t\$0\n\t}\n}', 'classe'),
  Snippet('try', 'try {\n\t\$1\n} catch (\${2:error}) {\n\t\$0\n}', 'try / catch'),
  Snippet('async', 'async function \${1:name}(\${2}) {\n\t\$0\n}', 'fonction async'),
  Snippet('log', 'console.log(\${1});', 'console.log'),
  Snippet('import', "import \${2:name} from '\${1:module}';", 'import'),
  Snippet('fetch', "const \${1:res} = await fetch('\${2:url}');\nconst \${3:data} = await \$1.json();", 'fetch JSON'),
];

const _java = <Snippet>[
  Snippet('main', 'public static void main(String[] args) {\n\t\$0\n}', 'méthode main'),
  Snippet('sout', 'System.out.println(\${1});', 'println'),
  Snippet('class', 'public class \${1:Name} {\n\t\$0\n}', 'classe'),
  Snippet('for', 'for (int \${1:i} = 0; \$1 < \${2:n}; \$1++) {\n\t\$0\n}', 'boucle for'),
  Snippet('foreach', 'for (\${1:var} \${2:item} : \${3:items}) {\n\t\$0\n}', 'for-each'),
  Snippet('if', 'if (\${1:condition}) {\n\t\$0\n}', 'condition'),
  Snippet('try', 'try {\n\t\$1\n} catch (\${2:Exception} e) {\n\t\$0\n}', 'try / catch'),
  Snippet('method', 'public \${1:void} \${2:name}(\${3}) {\n\t\$0\n}', 'méthode'),
];

const _kotlin = <Snippet>[
  Snippet('main', 'fun main() {\n\t\$0\n}', 'fonction main'),
  Snippet('fun', 'fun \${1:name}(\${2}): \${3:Unit} {\n\t\$0\n}', 'fonction'),
  Snippet('class', 'class \${1:Name}(\${2}) {\n\t\$0\n}', 'classe'),
  Snippet('data', 'data class \${1:Name}(val \${2:id}: \${3:Int})', 'data class'),
  Snippet('for', 'for (\${1:item} in \${2:items}) {\n\t\$0\n}', 'boucle for'),
  Snippet('when', 'when (\${1:value}) {\n\t\${2:else} -> \$0\n}', 'when'),
];

const _go = <Snippet>[
  Snippet('main', 'package main\n\nimport "fmt"\n\nfunc main() {\n\t\$0\n}', 'programme'),
  Snippet('func', 'func \${1:name}(\${2}) \${3:error} {\n\t\$0\n}', 'fonction'),
  Snippet('iferr', 'if err != nil {\n\treturn \${1:err}\n}', 'gestion d\'erreur'),
  Snippet('for', 'for \${1:i} := 0; \$1 < \${2:n}; \$1++ {\n\t\$0\n}', 'boucle for'),
  Snippet('forr', 'for \${1:_}, \${2:v} := range \${3:items} {\n\t\$0\n}', 'for range'),
  Snippet('struct', 'type \${1:Name} struct {\n\t\$0\n}', 'struct'),
  Snippet('pf', 'fmt.Printf("\${1:%v}\\\\n", \${2})', 'Printf'),
];

const _rust = <Snippet>[
  Snippet('fn', 'fn \${1:name}(\${2}) -> \${3:()} {\n\t\$0\n}', 'fonction'),
  Snippet('main', 'fn main() {\n\t\$0\n}', 'fonction main'),
  Snippet('struct', 'struct \${1:Name} {\n\t\$0\n}', 'struct'),
  Snippet('impl', 'impl \${1:Name} {\n\t\$0\n}', 'impl'),
  Snippet('enum', 'enum \${1:Name} {\n\t\$0\n}', 'enum'),
  Snippet('match', 'match \${1:value} {\n\t\${2:_} => \$0,\n}', 'match'),
  Snippet('for', 'for \${1:item} in \${2:items} {\n\t\$0\n}', 'boucle for'),
  Snippet('test', '#[test]\nfn \${1:name}() {\n\t\$0\n}', 'test'),
  Snippet('println', 'println!("\${1:{}}", \${2});', 'println!'),
];

const _csharp = <Snippet>[
  Snippet('class', 'public class \${1:Name}\n{\n\t\$0\n}', 'classe'),
  Snippet('method', 'public \${1:void} \${2:Name}(\${3})\n{\n\t\$0\n}', 'méthode'),
  Snippet('for', 'for (int \${1:i} = 0; \$1 < \${2:n}; \$1++)\n{\n\t\$0\n}', 'boucle for'),
  Snippet('foreach', 'foreach (var \${1:item} in \${2:items})\n{\n\t\$0\n}', 'foreach'),
  Snippet('cw', 'Console.WriteLine(\${1});', 'WriteLine'),
  Snippet('prop', 'public \${1:int} \${2:Name} { get; set; }', 'propriété'),
];

const _php = <Snippet>[
  Snippet('function', 'function \${1:name}(\${2}) {\n\t\$0\n}', 'fonction'),
  Snippet('class', 'class \${1:Name}\n{\n\tpublic function __construct(\${2})\n\t{\n\t\t\$0\n\t}\n}', 'classe'),
  Snippet('foreach', 'foreach (\\\$\${1:items} as \\\$\${2:item}) {\n\t\$0\n}', 'foreach'),
  Snippet('if', 'if (\${1:condition}) {\n\t\$0\n}', 'condition'),
  Snippet('echo', 'echo \${1};', 'echo'),
];

const _ruby = <Snippet>[
  Snippet('def', 'def \${1:name}(\${2})\n\t\$0\nend', 'méthode'),
  Snippet('class', 'class \${1:Name}\n\tdef initialize(\${2})\n\t\t\$0\n\tend\nend', 'classe'),
  Snippet('each', '\${1:items}.each do |\${2:item}|\n\t\$0\nend', 'each'),
  Snippet('if', 'if \${1:condition}\n\t\$0\nend', 'condition'),
];

const _dart = <Snippet>[
  Snippet('main', 'void main() {\n\t\$0\n}', 'fonction main'),
  Snippet('class', 'class \${1:Name} {\n\t\$0\n}', 'classe'),
  Snippet('stless', 'class \${1:Name} extends StatelessWidget {\n\tconst \$1({super.key});\n\n\t@override\n\tWidget build(BuildContext context) {\n\t\treturn \${0:const Placeholder()};\n\t}\n}', 'StatelessWidget'),
  Snippet('stful', 'class \${1:Name} extends StatefulWidget {\n\tconst \$1({super.key});\n\n\t@override\n\tState<\$1> createState() => _\${1}State();\n}\n\nclass _\${1}State extends State<\$1> {\n\t@override\n\tWidget build(BuildContext context) {\n\t\treturn \${0:const Placeholder()};\n\t}\n}', 'StatefulWidget'),
  Snippet('for', 'for (var \${1:i} = 0; \$1 < \${2:n}; \$1++) {\n\t\$0\n}', 'boucle for'),
  Snippet('forin', 'for (final \${1:item} in \${2:items}) {\n\t\$0\n}', 'for-in'),
];

const _shell = <Snippet>[
  Snippet('if', 'if [ \${1:condition} ]; then\n\t\$0\nfi', 'condition'),
  Snippet('for', 'for \${1:f} in \${2:*}; do\n\t\$0\ndone', 'boucle for'),
  Snippet('func', '\${1:name}() {\n\t\$0\n}', 'fonction'),
  Snippet('shebang', '#!/usr/bin/env bash\nset -euo pipefail\n\n\$0', 'en-tête de script'),
];

const _html = <Snippet>[
  Snippet('html5', '<!doctype html>\n<html lang="fr">\n<head>\n\t<meta charset="UTF-8">\n\t<meta name="viewport" content="width=device-width, initial-scale=1.0">\n\t<title>\${1:Titre}</title>\n</head>\n<body>\n\t\$0\n</body>\n</html>', 'page HTML5'),
  Snippet('div', '<div class="\${1}">\$0</div>', 'div'),
  Snippet('a', '<a href="\${1:#}">\$0</a>', 'lien'),
  Snippet('img', '<img src="\${1}" alt="\${2}">', 'image'),
  Snippet('script', '<script src="\${1:script.js}"></script>', 'script'),
  Snippet('link', '<link rel="stylesheet" href="\${1:style.css}">', 'feuille de style'),
  Snippet('ul', '<ul>\n\t<li>\$0</li>\n</ul>', 'liste'),
  Snippet('form', '<form action="\${1}" method="\${2:post}">\n\t\$0\n</form>', 'formulaire'),
];

const _sql = <Snippet>[
  Snippet('select', 'SELECT \${1:*}\nFROM \${2:table}\nWHERE \${3:condition};', 'SELECT'),
  Snippet('insert', 'INSERT INTO \${1:table} (\${2:columns})\nVALUES (\${3:values});', 'INSERT'),
  Snippet('create', 'CREATE TABLE \${1:name} (\n\tid INTEGER PRIMARY KEY,\n\t\$0\n);', 'CREATE TABLE'),
];

const _lua = <Snippet>[
  Snippet('function', 'function \${1:name}(\${2})\n\t\$0\nend', 'fonction'),
  Snippet('for', 'for \${1:i} = 1, \${2:n} do\n\t\$0\nend', 'boucle for'),
  Snippet('if', 'if \${1:condition} then\n\t\$0\nend', 'condition'),
];

const _gdscript = <Snippet>[
  Snippet('func', 'func \${1:name}(\${2}) -> \${3:void}:\n\t\$0', 'fonction'),
  Snippet('ready', 'func _ready() -> void:\n\t\$0', '_ready'),
  Snippet('process', 'func _process(delta: float) -> void:\n\t\$0', '_process'),
  Snippet('physics', 'func _physics_process(delta: float) -> void:\n\t\$0', '_physics_process'),
  Snippet('export', '@export var \${1:name}: \${2:float} = \${0:0.0}', '@export'),
  Snippet('signal', 'signal \${1:name}(\${2})', 'signal'),
  Snippet('onready', '@onready var \${1:node} := \$\${0:Node}', '@onready'),
];

const _byLanguage = <String, List<Snippet>>{
  'c': _c,
  'cpp': _cpp,
  'arduino': _cpp,
  'python': _python,
  'javascript': _js,
  'typescript': _js,
  'vue-sfc': _js,
  'svelte-sfc': _js,
  'java': _java,
  'kotlin': _kotlin,
  'go': _go,
  'rust': _rust,
  'csharp': _csharp,
  'php': _php,
  'ruby': _ruby,
  'dart': _dart,
  'shell': _shell,
  'html': _html,
  'sql': _sql,
  'lua': _lua,
  'gdscript': _gdscript,
  'http': _http,
};

const _http = [
  Snippet('get', 'GET \${1:{{host}}}/\${2:path}\nAccept: application/json\n\$0', 'requête GET'),
  Snippet('post', 'POST \${1:{{host}}}/\${2:path}\nContent-Type: application/json\n\n{\n\t"\${3:key}": "\${4:value}"\n}\$0', 'requête POST JSON'),
  Snippet('auth', 'Authorization: Bearer \${1:{{token}}}', 'en-tête Bearer'),
  Snippet('var', '@\${1:host} = \${2:http://127.0.0.1:8000}', 'variable de fichier'),
  Snippet('sep', '### \${1:Nom de la requête}\n\$0', 'nouvelle requête'),
];

List<Snippet> snippetsFor(String? languageId) => _byLanguage[languageId] ?? const [];
