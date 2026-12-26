// 列表上方的搜索框.
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      autocorrect: false,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        fillColor: colors.surfaceContainer,
        border: _border(Colors.transparent),
        enabledBorder: _border(Colors.transparent),
        focusedBorder: _border(colors.outline),
        prefixIcon: Icon(Icons.search_rounded, color: colors.onSurfaceVariant),
      ),
    );
  }

  OutlineInputBorder _border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(cardRadius),
    borderSide: BorderSide(color: color),
  );
}
