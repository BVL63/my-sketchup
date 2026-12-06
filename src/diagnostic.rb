# encoding: UTF-8
module BVLKonstruktor
  def self.diagnostic_walk(node, transform, path, lines, counts, depth=0)
    raise 'Превышен предел вложенности' if depth > 64
    raise 'Предел проверки: 1000 групп' if counts[:nodes] >= 1000
    counts[:nodes] += 1
    counts[node.is_a?(Sketchup::Group) ? :groups : :components] += 1
    name = node.name.to_s.encode(Encoding::UTF_8)
    name = '(без имени)' if name.empty?
    path = path + [name + ' [ID ' + node.entityID.to_s + ']']
    es = contents(node).to_a.reject { |e| e.is_a?(Sketchup::Dimension) || dimension_group?(e) }
    nested = es.select { |e| group_like?(e) }
    faces = es.grep(Sketchup::Face)
    edges = es.grep(Sketchup::Edge)
    bb = node.bounds
    dims = [bb.width,bb.height,bb.depth].map { |v| (v.to_f*25.4).round(3) }
    lines << ('  '*depth + path.last + ' | ' + dims.join(' x ') + ' мм | граней: ' + faces.length.to_s + ', рёбер: ' + edges.length.to_s)
    types = es.group_by { |e| e.class.to_s }.map { |k,v| k + ': ' + v.length.to_s }
    lines << ('  '*depth + types.join(', '))
    if !nested.empty?
      if es.length != nested.length || node.material
        counts[:errors] += 1
        lines << ('ОШИБКА: ' + path.join(' / ') + ' — ' + (es.length != nested.length ? 'Смешанная геометрия' : 'Материал общей группы'))
      end
      nested.each { |child| diagnostic_walk(child, transform * child.transformation, path, lines, counts, depth+1) }
    else
      begin
        export_part(node, transform)
        counts[:ok] += 1
        lines << 'Экспорт: OK'
      rescue StandardError => e
        counts[:errors] += 1
        lines << ('ОШИБКА: ' + path.join(' / ') + ' — ' + e.message.to_s.encode(Encoding::UTF_8))
      end
    end
  end
  def self.diagnose_model
    model = Sketchup.active_model
    sel = model.selection.to_a
    if model.active_path || sel.length != 1 || !group_like?(sel[0])
      UI.messagebox('Выйдите из редактирования и выберите одну группу или компонент.')
      return
    end
    lines = []
    counts = {:nodes=>0,:groups=>0,:components=>0,:ok=>0,:errors=>0}
    status = 'Проверка завершена.'
    begin
      diagnostic_walk(sel[0],sel[0].transformation,[],lines,counts)
    rescue StandardError => e
      status = 'Проверка неполная: ' + e.message.to_s.encode(Encoding::UTF_8)
    end
    summary = "MySketchUp 0.5.5 — Проверка модели\n#{status}\nГрупп: #{counts[:groups]}, компонентов: #{counts[:components]}\nДеталей без ошибок: #{counts[:ok]}, ошибок: #{counts[:errors]}\nГабариты в координатах родительской группы.\n"
    file = UI.savepanel('Сохранить отчёт проверки', '', 'MySketchUp_diagnostic.txt')
    return unless file
    file += '.txt' unless file.downcase.end_with?('.txt')
    return if File.exist?(file) && UI.messagebox('Заменить отчёт?', MB_YESNO) != IDYES
    File.open(file,'wb') { |io| io.write("\uFEFF" + summary + "\n" + lines.join("\n")) }
    UI.messagebox(summary + "\nОтчёт сохранён.")
  rescue StandardError => e
    UI.messagebox('Ошибка диагностики: ' + e.message.to_s)
  end
end
