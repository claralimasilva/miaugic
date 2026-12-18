/// Each row has equal-width cells. Zero is a deliberate empty spot; seat
/// numbers are assigned left-to-right, top-to-bottom without changing IDs.
class MesaLayout {
  const MesaLayout(this.id, this.label, this.rows);

  final String id;
  final String label;
  final List<List<int>> rows;

  Iterable<({double x, double y, double width, double height})>
  get seats sync* {
    for (var y = 0; y < rows.length; y++) {
      for (var x = 0; x < rows[y].length; x++) {
        if (rows[y][x] == 0) continue;
        yield (
          x: x / rows[y].length,
          y: y / rows.length,
          width: 1 / rows[y].length,
          height: 1 / rows.length,
        );
      }
    }
  }
}

enum MesaFacing {
  across('Voltados para a mesa', null),
  upright('Todos para baixo (0°)', 0),
  clockwise('Todos à direita (90°)', 1),
  flipped('Todos para cima (180°)', 2),
  counterclockwise('Todos à esquerda (270°)', 3);

  const MesaFacing(this.label, this.turns);
  final String label;
  final int? turns;
}

const mesaLayouts = <int, List<MesaLayout>>{
  2: [
    MesaLayout('default', 'Frente a frente', [
      [1],
      [1],
    ]),
    MesaLayout('pair', 'Lado a lado', [
      [1, 1],
    ]),
  ],
  3: [
    MesaLayout('default', 'Painel amplo em cima', [
      [1],
      [1, 1],
    ]),
    MesaLayout('wide-bottom', 'Painel amplo embaixo', [
      [1, 1],
      [1],
    ]),
    MesaLayout('three-columns', 'Três colunas', [
      [1, 1, 1],
    ]),
    MesaLayout('three-rows', 'Três fileiras', [
      [1],
      [1],
      [1],
    ]),
  ],
  4: [
    MesaLayout('default', 'Grade 2 × 2', [
      [1, 1],
      [1, 1],
    ]),
    MesaLayout('wide-top', 'Um em cima, três embaixo', [
      [1],
      [1, 1, 1],
    ]),
    MesaLayout('wide-bottom', 'Três em cima, um embaixo', [
      [1, 1, 1],
      [1],
    ]),
    MesaLayout('wide-ends', 'Extremos amplos', [
      [1],
      [1, 1],
      [1],
    ]),
    MesaLayout('offset', 'Cadeiras alternadas', [
      [1, 1, 0],
      [0, 1, 1],
    ]),
  ],
  5: [
    MesaLayout('default', 'Dois em cima, três embaixo', [
      [1, 1],
      [1, 1, 1],
    ]),
    MesaLayout('three-top', 'Três em cima, dois embaixo', [
      [1, 1, 1],
      [1, 1],
    ]),
    MesaLayout('wide-top', 'Painel amplo em cima', [
      [1],
      [1, 1],
      [1, 1],
    ]),
    MesaLayout('wide-bottom', 'Painel amplo embaixo', [
      [1, 1],
      [1, 1],
      [1],
    ]),
    MesaLayout('offset', 'Canto livre', [
      [1, 1, 1],
      [0, 1, 1],
    ]),
  ],
  6: [
    MesaLayout('default', 'Grade 3 × 2', [
      [1, 1, 1],
      [1, 1, 1],
    ]),
    MesaLayout('three-rows', 'Grade 2 × 3', [
      [1, 1],
      [1, 1],
      [1, 1],
    ]),
    MesaLayout('wide-ends', 'Extremos amplos', [
      [1],
      [1, 1, 1, 1],
      [1],
    ]),
    MesaLayout('offset', 'Fileiras alternadas', [
      [1, 1, 1, 0],
      [0, 1, 1, 1],
    ]),
  ],
};

MesaLayout mesaLayoutFor(int count, String? id) {
  final choices = mesaLayouts[count]!;
  return choices.firstWhere(
    (choice) => choice.id == id,
    orElse: () => choices.first,
  );
}
