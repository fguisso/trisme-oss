const visualizeCommand = '/visualize';

final _invocation = RegExp(
  r'(?:^|\s)/visualize(?=\s+\S)',
  caseSensitive: false,
);
const _instructionsStart = '<trisme-visualize>\n';
const _instructionsEnd = '\n</trisme-visualize>\n\n';

const _instructions = '''
O usuário pediu um Visualize no Trisme. O comando /visualize seleciona o formato da resposta. Use o restante da mensagem como o pedido.

Entregue a visualização completa na resposta final em um único bloco iniciado por uma linha com três crases e a linguagem visualize, e encerrado por uma linha com três crases. Dentro do bloco, use um fragmento HTML. Incorpore CSS, SVG e JavaScript necessários ao próprio fragmento, sem recursos de rede.

Faça a visualização parecer parte do chat do Trisme. Comece pelo título ou pelo conteúdo principal e remova selos, subtítulos decorativos e molduras repetidas. Use a tipografia e os controles nativos do fragmento. Agrupe seções com trisme-stack. Use trisme-grid e trisme-stat para as métricas principais e trisme-panel apenas quando a superfície ajudar a agrupar conteúdo. Em abas, use button com role="tab", dentro de role="tablist", e mantenha aria-selected, aria-controls e hidden dos painéis sincronizados.

Use fundo transparente ou var(--card) e, para superfícies secundárias, var(--surface-muted) ou var(--surface-raised). Use var(--foreground) para texto essencial, var(--muted-foreground) para texto auxiliar e var(--border) para divisórias. Evite cores fixas para texto, superfícies e bordas. Confira o contraste em temas claro e escuro. Reserve --chart-1 a --chart-4 para séries e use rótulos, formas ou traços para distinguir os dados além da cor.

Planeje o layout para uma coluna de chat de 320 px. Quebre abas e rótulos em linhas e empilhe grupos antes de comprimir o conteúdo. Dê aos controles alvos de toque amplos, rótulos visíveis e foco perceptível. Mostre o valor atualizado junto ao controle. Em diagramas SVG, use viewBox e mantenha rótulos legíveis. Se os rótulos ficarem pequenos, empilhe os grupos em vez de apenas reduzir o diagrama. Use animação só quando ajudar a entender uma mudança e respeite prefers-reduced-motion.

Em gráficos com meses, use abreviações compactas no eixo e nas barras, como Jan, Fev e Mar, cada uma inteira em uma linha. Mostre os nomes completos no detalhe da seleção e nos rótulos acessíveis. Use variáveis CSS para as cores. Se desenhar em canvas, redesenhe as cores ao receber o evento trisme-theme-change, preservando os filtros e a seleção.

Se houver valores que o usuário possa editar e devolver à conversa, comece o fragmento com um comentário neste formato. Declare os campos que vão ser enviados.
<!-- trisme-form
{"id":"cenario","source":"html","fields":[{"id":"valor","label":"Valor","type":"number","min":0,"max":100}]}
-->
Use até oito campos com ids únicos de até 32 caracteres e rótulos de até 64 caracteres. Cada id começa com letra minúscula e usa letras minúsculas, dígitos, hífen ou sublinhado. Os tipos aceitos são number e text. Para números, declare limites razoáveis quando aplicáveis. Ligue cada campo declarado a um único controle HTML com data-trisme-field igual ao id. Se mudar um controle por script, dispare input ou change. O Trisme lê, valida e mostra esses valores antes de enviar. Os botões nativos de revisão e envio ficam fora do HTML.

Se receber uma mensagem iniciada por Dados do Visualize, use o JSON seguinte para identificar a visualização e os valores escolhidos. Confirme o que recebeu e aplique os valores ao cenário na mesma conversa. Se o pedido for para ajustar uma visualização existente, reaproveite seus dados e mantenha os ids dos campos compatíveis.''';

String prepareVisualizePrompt(String text) =>
    !text.startsWith(_instructionsStart) && _invocation.hasMatch(text)
    ? '$_instructionsStart$_instructions$_instructionsEnd$text'
    : text;

String displayVisualizePrompt(String text) {
  if (!text.startsWith(_instructionsStart)) return text;
  final end = text.indexOf(_instructionsEnd, _instructionsStart.length);
  if (end < 0) return text;
  final request = text.substring(end + _instructionsEnd.length);
  return _invocation.hasMatch(request) ? request : text;
}
