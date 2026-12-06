# encoding: UTF-8
module BVLKonstruktor
  def self.scan_scope
    model=Sketchup.active_model
    raise 'Выйдите из режима редактирования группы' if model.active_path
    selected=model.selection.to_a
    whole=selected.empty?
    source=whole ? model.entities.to_a : selected
    helpers=source.select { |e| helper_entity?(e) }
    objects=source.reject { |e| helper_entity?(e) }
    roots=objects.select { |e| group_like?(e) }
    other=objects.reject { |e| group_like?(e) }
    unless other.empty?
      types=other.group_by { |e| e.typename }.map { |k,v| "#{k}: #{v.length}" }.join(', ')
      raise "Экспорт отменён: вне групп есть объекты (#{types}). Объедините их в группы или выберите нужные сборки."
    end
    raise 'Нет групп или компонентов для экспорта' if roots.empty?
    pairs=[]
    errors=[]
    roots.each do |root|
      begin
        local=[]
        collect_parts(root,root.transformation,local)
        raise 'Нет распознанных деталей' if local.empty?
        pairs.concat(local)
      rescue StandardError => e
        errors << "ID #{root.entityID} #{root.name}: #{e.message}"
      end
    end
    raise "Не все сборки распознаны:\n"+errors.join("\n") unless errors.empty?
    raise 'Слишком много деталей (максимум 1000)' if pairs.length > 1000
    outside=model.entities.to_a.select { |e| group_like?(e) && !helper_entity?(e) && !roots.include?(e) }
    title=whole ? 'Вся модель' : 'Выделенные сборки'
    summary="#{title}\nГрупп и компонентов верхнего уровня: #{roots.length}\nНайдено деталей: #{pairs.count { |p| part_record?(p[1]) }}\nКрепёж: #{pairs.count { |p| p[1]['category']=='fastener' }}\nФурнитура: #{pairs.count { |p| p[1]['category']=='hardware' }}\nВспомогательных объектов верхнего уровня исключено: #{helpers.length}"
    unless whole
      summary+="\nВНИМАНИЕ: вне выделения ещё #{outside.length} групп/компонентов." unless outside.empty?
    end
    name=roots.length==1 ? roots.first.name.to_s : File.basename(model.path.to_s,'.skp')
    [name,pairs,summary,roots]
  end
  def self.export_scope
    name,pairs,summary,roots=scan_scope
    [name,pairs.map { |pair| pair[1] },summary]
  end
  def self.diagnose_scope
    name,pairs,summary,roots=scan_scope
    lines=["MySketchUp #{UPDATE_VERSION} — Проверка деталей",summary]
    pairs.each { |node,p| lines << (p['name'].to_s+' — '+(part_record?(p) ? p['size'].sort.reverse.join(' × ')+' мм' : p['category']+' '+p['type_size'].to_s)) }
    file=UI.savepanel('Сохранить отчёт','','MySketchUp_parts.txt')
    return unless file
    file+='.txt' unless file.downcase.end_with?('.txt')
    return if File.exist?(file) && UI.messagebox('Заменить отчёт?',MB_YESNO)!=IDYES
    File.open(file,'wb') { |io| io.write("\uFEFF"+lines.join("\n")) }
    UI.messagebox(summary)
  rescue StandardError=>e
    UI.messagebox(e.message)
  end
end
