# encoding: UTF-8
require 'sketchup.rb'
require 'json'
module BVLKonstruktor
  def self.vector(v, positive)
    raise 'Ожидаются три числа' unless v.is_a?(Array) && v.length == 3 && v.all? { |n| (n.is_a?(Integer) || n.is_a?(Float)) && n.to_f.finite? && n.abs <= 1000000 && (!positive || n >= 0.1) }
    v.map { |n| n.to_f.mm }
  end
  def self.import
    path = UI.openpanel('Загрузить модель JSON', '', 'JSON|*.json||')
    return unless path
    model = Sketchup.active_model
    started = false
    begin
      raise 'Файл больше 2 МБ' if File.size(path) > 2*1024*1024
      data = JSON.parse(File.read(path, :encoding => 'UTF-8').sub(/\A\uFEFF/, ''))
      raise 'Неверный формат модели' unless data.is_a?(Hash) && ['konstruktor-1','konstruktor-2'].include?(data['format']) && data['units'] == 'mm' && data['parts'].is_a?(Array) && data['parts'].length.between?(1,1000)
      raise 'Файл содержит крепёж или фурнитуру. Импорт их геометрии пока не поддерживается; модель не изменена.' if data['accessories'].is_a?(Array) && !data['accessories'].empty?
      parts = data['parts'].map do |p|
        raise 'Неверная деталь' unless p.is_a?(Hash)
        color = p['color']
        raise 'Неверный цвет RGB' if color && !(color.is_a?(Array) && color.length == 3 && color.all? { |n| n.is_a?(Integer) && n.between?(0,255) })
        [p['name'].to_s[0,120], vector(p['origin'],false), vector(p['size'],true), color, p['material'].to_s[0,120], part_axes(p['axes'])]
      end
      model.start_operation('MySketchUp: импорт', true)
      started = true
      root = model.active_entities.add_group
      root.name = data['name'].to_s[0,120]
      parts.each do |name, origin, size, color, material, axes|
        x,y,z = origin; w,d,h = size
        g = root.entities.add_group
        g.name = name
        g.set_attribute('Konstruktor', 'material', material) unless material.empty?
        f = g.entities.add_face([0,0,0],[w,0,0],[w,d,0],[0,d,0])
        raise 'Не удалось создать грань' unless f
        f.reverse! if f.normal.z < 0
        f.pushpull(h)
        g.transform!(part_transform([x,y,z],axes))
        g.material = Sketchup::Color.new(*color) if color
      end
      model.commit_operation
      started = false
      model.active_view.zoom_extents
      UI.messagebox("Загружено деталей: #{parts.length}")
    rescue StandardError => e
      model.abort_operation if started
      UI.messagebox("Ошибка импорта: #{e.message}")
    end
  end
  # Only lossless, axis-aligned rectangular solids in model coordinates.
  def self.export_part(group, transform)
    es = contents(group).to_a.reject { |e| e.is_a?(Sketchup::Dimension) || dimension_group?(e) }
    faces = es.grep(Sketchup::Face)
    edges = es.grep(Sketchup::Edge)
    raise "Не прямоугольная деталь: #{group.name}" unless faces.length == 6 && edges.length == 12 && es.length == 18 && faces.all? { |f| f.loops.length == 1 && f.vertices.length == 4 }
    raise "Материалы на гранях не поддерживаются: #{group.name}" if faces.any? { |f| f.material || f.back_material }
    pts = edges.flat_map { |e| e.vertices }.uniq.map { |v| v.position.transform(transform) }
    raise "Не прямоугольная деталь: #{group.name}" unless pts.length == 8
    coords = pts.map { |pt| [pt.x.to_f*25.4, pt.y.to_f*25.4, pt.z.to_f*25.4] }
    low = (0..2).map { |i| coords.map { |a| a[i] }.min }
    high = (0..2).map { |i| coords.map { |a| a[i] }.max }
    size = (0..2).map { |i| high[i]-low[i] }
    corners = coords.map do |a|
      (0..2).map do |i|
        if (a[i]-low[i]).abs < 0.00001 then 0
        elsif (a[i]-high[i]).abs < 0.00001 then 1
        else raise "Наклонная или непрямоугольная деталь: #{group.name}"
        end
      end
    end
    raise "Не прямоугольная деталь: #{group.name}" unless corners.uniq.length == 8
    faces.each do |f|
      a = f.vertices.map { |v| pt = v.position.transform(transform); [pt.x.to_f*25.4,pt.y.to_f*25.4,pt.z.to_f*25.4] }
      raise "Наклонная грань: #{group.name}" unless (0..2).any? { |i| vals=a.map { |v| v[i] }; vals.max-vals.min < 0.00001 }
    end
    origin = low.map { |n| n.round(6) }; size = size.map { |n| n.round(6) }
    vector(origin,false); vector(size,true)
    part = {'name'=>group.name.to_s[0,120], 'origin'=>origin, 'size'=>size}
    material = group.get_attribute('Konstruktor', 'material', '')
    part['material'] = material unless material.empty?
    mat = group.material
    if mat
      raise "Текстура или прозрачность не поддерживается: #{group.name}" if mat.texture || mat.alpha < 0.99999
      c = mat.color; part['color'] = [c.red,c.green,c.blue]
    end
    part
  end
  def self.export
    model = Sketchup.active_model
    begin
      name, parts, summary = export_scope
      return unless UI.messagebox(summary + "\n\nСохранить JSON?", MB_YESNO) == IDYES
      accessories=parts.reject { |p| part_record?(p) }
      parts=parts.select { |p| part_record?(p) }
      data = {'format'=>'konstruktor-2','units'=>'mm','name'=>name[0,120],'parts'=>parts}
      unless accessories.empty?
        data['format']='konstruktor-3'
        data['accessories']=accessories
      end
      payload = JSON.pretty_generate(data)
      raise 'Файл больше 2 МБ' if payload.bytesize > 2*1024*1024
      path = UI.savepanel('Сохранить модель JSON', '', 'model.json')
      return unless path
      path += '.json' unless path.downcase.end_with?('.json')
      if File.exist?(path)
        return unless UI.messagebox('Файл уже существует. Заменить?', MB_YESNO) == IDYES
      end
      File.open(path, 'wb') { |f| f.write(payload) }
      UI.messagebox("Экспортировано деталей: #{parts.length}; комплектующих: #{accessories.length}")
    rescue StandardError => e
      UI.messagebox("Ошибка экспорта: #{e.message}")
    end
  end
  def self.group_like?(e)
    e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
  end
  def self.contents(e)
    e.is_a?(Sketchup::Group) ? e.entities : e.definition.entities
  end
  def self.dimension_group?(e)
    return false unless group_like?(e)
    return true if e.get_attribute('Konstruktor','dimension_owner',nil)
    es = contents(e).to_a
    !es.empty? && es.all? { |x| x.is_a?(Sketchup::Dimension) }
  end
  def self.collect_parts(node, transform, pairs)
    return if dimension_group?(node)
    es = contents(node).to_a.reject { |e| e.is_a?(Sketchup::Dimension) || dimension_group?(e) }
    nested = es.select { |e| group_like?(e) }
    if !nested.empty?
      raise "Смешанная геометрия в сборке: #{node.name}" unless es.length == nested.length
      raise "Материал общей группы не поддерживается: #{node.name}" if node.material
      nested.each { |e| collect_parts(e, transform * e.transformation, pairs) }
    else
      pairs << [node, export_part(node, transform)]
    end
    raise 'Слишком много деталей' if pairs.length > 1000
  end
  def self.selected_pairs
    model = Sketchup.active_model
    raise 'Выйдите из режима редактирования группы' if model.active_path
    sel = model.selection.to_a
    raise 'Выберите одну группу или компонент конструкции' unless sel.length == 1 && group_like?(sel[0])
    root = sel[0]
    pairs = []
    collect_parts(root, root.transformation, pairs)
    raise 'Нет деталей' if pairs.empty?
    [root, pairs]
  end
  def self.selected_parts
    root, pairs = selected_pairs
    [root, pairs.map { |pair| pair[1] }]
  end
  def self.report_rows(parts)
    rows = {}
    parts.each do |p|
      d = p['size'].sort.reverse
      name = p['name'].to_s
    name = 'Деталь' if name =~ /\AID \d+(?: \/ \d+)?\z/
      name = 'Боковина' if ['Левая боковина', 'Правая боковина'].include?(name)
      key = [name, d, p['material'].to_s, p['color']]
      if rows[key]
        rows[key][4] += 1
      else
        rows[key] = [name, d[0], d[1], d[2], 1, p['material'].to_s]
      end
    end
    rows.values
  end
  def self.html_escape(value)
    value.to_s.encode(Encoding::UTF_8).gsub('&','&amp;').gsub('<','&lt;').gsub('>','&gt;').gsub('"','&quot;').gsub("'",'&#39;')
  end
  def self.display_number(value)
    ('%.6f' % value).sub(/0+$/, '').sub(/\.$/, '').tr('.', ',')
  end
  def self.report_key(p)
    name = p['name'].to_s
    name = 'Деталь' if name =~ /\AID \d+(?: \/ \d+)?\z/
    name = 'Боковина' if ['Левая боковина', 'Правая боковина'].include?(name)
    [name, p['size'].sort.reverse, p['material'].to_s, p['color']]
  end
  # Temporary view drawing only; no changes to model entities or materials.
  class ReportHighlightTool
    attr_accessor :parts
    attr_reader :active
    def initialize
      @parts = []; @active = false
    end
    def activate
      @active = true
    end
    def deactivate(view)
      @active = false; view.invalidate
    end
    def suspend(view)
      @active = false; view.invalidate
    end
    def resume(view)
      @active = true; view.invalidate
    end
    def onCancel(reason, view)
      @parts = []; view.invalidate
    end
    def draw(view)
      view.drawing_color = Sketchup::Color.new(0, 125, 230)
      view.line_width = 3
      @parts.each do |p|
        w,d,h = p['size'].map { |v| v.mm }; tr = BVLKonstruktor.part_transform(p['origin'].map { |v| v.mm }, BVLKonstruktor.part_axes(p['axes']))
        pts = [[0,0,0],[w,0,0],[w,d,0],[0,d,0],[0,0,h],[w,0,h],[w,d,h],[0,d,h]].map { |a| Geom::Point3d.new(a).transform(tr) }
        indices = [0,1,1,2,2,3,3,0,4,5,5,6,6,7,7,4,0,4,1,5,2,6,3,7]
        view.draw(GL_LINES, indices.map { |i| pts[i] })
      end
    end
  end
  def self.specification
    scope_name, pairs, scope_summary, roots = scan_scope
    all_items=pairs.map { |pair| pair[1] }
    accessories=all_items.reject { |p| part_record?(p) }
    parts=all_items.select { |p| part_record?(p) }
    fasteners=accessories.count { |p| p['category']=='fastener' }
    hardware=accessories.count { |p| p['category']=='hardware' }
    fastener_html=accessory_html(accessories,'fastener')
    hardware_html=accessory_html(accessories,'hardware')
    rows = report_rows(parts)
    groups = parts.group_by { |p| report_key(p) }.values
    ordered = rows.each_index.sort_by { |i| r=rows[i]; [r[3],-r[1],-r[2],r[0].to_s,i] }
    rows = ordered.map { |i| rows[i] }
    groups = ordered.map { |i| groups[i] }
    area = Hash.new(0.0)
    parts.each do |p|
      d = p['size'].sort.reverse
      material = p['material'].to_s
      material = 'Не назначен' if material.empty?
      area[[material,d[2]]] += d[0]*d[1]/1000000.0
    end
    area_html = area.map { |key,value| html_escape(key[0]) + ' · ' + display_number(key[1]) + ' мм: ' + display_number(value.round(4)) + ' м²' }.join('<br>')
    total_area = display_number(area.values.inject(0.0,:+).round(4))
    body = rows.each_with_index.map do |r,i|
      cells = [i+1, r[0], display_number(r[1]), display_number(r[2]), display_number(r[3]), r[4], r[5].empty? ? '—' : r[5]]
      '<tr data-index="' + i.to_s + '">' + cells.map { |v| '<td>' + html_escape(v) + '</td>' }.join + '</tr>'
    end.join
    scope_label = scope_summary.lines.first.to_s.strip
    scope_warning = scope_summary.lines.select { |line| line.include?('ВНИМАНИЕ') }.join.strip
    html = <<-HTML
<!doctype html><html lang="ru"><head><meta charset="utf-8"><style>
*{box-sizing:border-box}body{font:13px Arial,sans-serif;color:#263541;margin:0;background:#fff}header{padding:12px 14px;border-bottom:1px solid #dce2e6;display:flex;align-items:center;justify-content:space-between;gap:12px}h1{font-size:16px;margin:0;overflow-wrap:anywhere}header span{color:#5d6b75;white-space:nowrap}.body{padding:10px 14px 58px}table{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums}th,td{padding:7px 8px;border-bottom:1px solid #dce2e6;text-align:right}th{background:#edf2f5;font-weight:600}td:nth-child(2),th:nth-child(2),td:last-child,th:last-child{text-align:left;overflow-wrap:anywhere}tr:nth-child(even){background:#f8fafb}tbody tr:hover{background:#e9f1f5}summary{display:flex;justify-content:space-between;padding-top:10px;color:#596775}strong{color:#263541}footer{position:fixed;bottom:0;left:0;right:0;display:flex;gap:8px;padding:9px 14px;background:#f7f9fa;border-top:1px solid #dce2e6}button{font:inherit;border:1px solid #b9c5cd;border-radius:3px;background:white;color:#263541;padding:6px 12px;cursor:pointer}button:hover{background:#e5edf2}.close{margin-left:auto}@media print{footer{display:none}.body{padding-bottom:0}header{padding-top:0}}
tbody tr{cursor:pointer}tbody tr.selected{background:#cce4f7}th{cursor:pointer;white-space:nowrap}th.sorted:after{content:attr(data-arrow);padding-left:4px}.area{padding-top:8px;color:#596775}.detail{padding:10px;background:#f2f6f8;border:1px solid #dce2e6;margin-top:8px}.detail[hidden]{display:none}
html,body{height:100%;overflow:hidden}body{display:flex;flex-direction:column}header{flex:0 0 auto;padding:8px 12px;gap:8px;flex-wrap:wrap}h1{font-size:14px}header span{font-size:12px;white-space:normal}.body{display:flex;flex-direction:column;flex:1 1 auto;min-height:0;padding:0 12px}.scope{flex:none;padding:5px 0;color:#596775;font-size:12px}.warning{color:#875311}.table-scroll{flex:1 1 auto;min-height:0;overflow:auto;border:1px solid #dce2e6}table{border-collapse:separate;border-spacing:0}thead th{position:sticky;top:0;z-index:2;background:#edf2f5}th,td{padding:5px 6px}summary{flex:none;padding:6px 0}.area{flex:none;padding:0 0 6px}.area details{font-size:12px}.area details summary{display:block;cursor:pointer;padding:2px 0}.area-breakdown{max-height:60px;overflow:auto}.detail{flex:none;padding:5px;margin:0 0 5px;max-height:40px;overflow:auto}footer{position:static;flex:none;padding:6px 12px}button{padding:5px 10px}@media print{html,body{height:auto;overflow:visible;display:block}.body{display:block}.table-scroll{overflow:visible;border:0}thead{display:table-header-group}thead th{position:static}.area-breakdown{max-height:none;overflow:visible}footer{display:none!important}}
.totals{display:flex;flex:0 0 auto;align-items:center;gap:6px;padding:5px 0;color:#596775}.total-area{margin-left:auto}#area-toggle{padding:1px 7px;line-height:18px}.area-breakdown{flex:0 0 auto;max-height:60px;overflow:auto;padding:3px 0;color:#596775;font-size:12px}.area-breakdown[hidden]{display:none}@media print{#area-toggle{display:none}.area-breakdown{max-height:none;overflow:visible}}table{table-layout:fixed;min-width:475px}th,td{padding:4px 5px}td:nth-child(1),td:nth-child(3),td:nth-child(4),td:nth-child(5),td:nth-child(6){text-align:right;white-space:nowrap}td:last-child,td:nth-child(2){white-space:normal;word-wrap:break-word}thead th{font-size:12px}.tabs{display:flex;flex:none;gap:3px;padding:0 0 4px}.tabs button{padding:4px 8px}.tabs button.on{background:#dce8f2;font-weight:bold}.panel[hidden],.totals[hidden]{display:none}.accessory td:nth-child(3),.accessory td:nth-child(4){text-align:left;white-space:normal;word-wrap:break-word}.accessory td:last-child{text-align:right}@media print{.tabs{display:none}.panel[hidden]{display:block!important}.panel{margin-bottom:12px}}</style></head><body><header><h1>#{html_escape(scope_name.empty? ? 'Спецификация' : scope_name)}</h1></header><div class="body"><div class="scope">#{html_escape(scope_label)} · размеры в мм <span class="warning">#{html_escape(scope_warning)}</span></div><div class="tabs"><button class="on" data-tab="parts">Детали (#{parts.length})</button><button data-tab="fastener">Крепёж (#{fasteners})</button><button data-tab="hardware">Фурнитура (#{hardware})</button></div><div class="table-scroll"><div class="panel" id="parts-panel"><table><colgroup><col style="width:32px"><col style="width:105px"><col style="width:64px"><col style="width:64px"><col style="width:54px"><col style="width:44px"><col></colgroup><thead><tr><th>№</th><th>Деталь</th><th>Длина</th><th>Ширина</th><th>Толщ.</th><th>Кол.</th><th>Материал</th></tr></thead><tbody>#{body}</tbody></table></div><div class="panel" id="fastener-panel" hidden>#{fastener_html}</div><div class="panel" id="hardware-panel" hidden>#{hardware_html}</div></div><div class="totals" id="parts-totals"><span>Всего: <strong>#{parts.length} шт.</strong></span><span class="total-area">Площадь: <strong>#{total_area} м²</strong></span><button type="button" id="area-toggle" aria-label="Площадь по материалам и толщине" aria-expanded="false" title="По материалам и толщине">▾</button></div><div id="area-breakdown" class="area-breakdown" hidden>#{area_html}</div><div class="totals" id="accessory-totals" hidden></div><div id="detail" class="detail" hidden></div></div><footer><button onclick="sketchup.export_csv()">Экспорт CSV</button><button onclick="window.print()">Печать</button><button class="close" onclick="sketchup.close_report()">Закрыть</button></footer><script>
(function(){
var table=document.querySelector('#parts-panel table'), body=table.tBodies[0], selected=null, col=-1, dir=1;
var headers=table.tHead.rows[0].cells;
var toggle=document.getElementById("area-toggle"), breakdown=document.getElementById("area-breakdown");toggle.onclick=function(){breakdown.hidden=!breakdown.hidden;toggle.setAttribute("aria-expanded",String(!breakdown.hidden));toggle.textContent=breakdown.hidden?"▾":"▴";};
var counts={fastener:#{fasteners},hardware:#{hardware}};Array.prototype.forEach.call(document.querySelectorAll(".tabs button"),function(b){b.onclick=function(){var t=b.getAttribute("data-tab");Array.prototype.forEach.call(document.querySelectorAll(".tabs button"),function(x){x.classList.toggle("on",x===b);});Array.prototype.forEach.call(document.querySelectorAll(".panel"),function(p){p.hidden=p.id!==t+"-panel";});document.getElementById("parts-totals").hidden=t!=="parts";var a=document.getElementById("accessory-totals");a.hidden=t==="parts";a.textContent=t==="parts"?"":"Всего: "+counts[t]+" шт.";breakdown.hidden=true;toggle.textContent="▾";toggle.setAttribute("aria-expanded","false");document.getElementById("detail").hidden=true;sketchup.clear_highlight();};});
function select(r){if(selected)selected.classList.remove('selected');selected=r;r.classList.add('selected');sketchup.highlight_part(Number(r.getAttribute('data-index')));}
Array.prototype.forEach.call(body.rows,function(r){r.onclick=function(){select(r);};r.ondblclick=function(){select(r);var d=document.getElementById('detail');d.hidden=false;d.textContent=r.cells[1].textContent+' — '+r.cells[2].textContent+' × '+r.cells[3].textContent+' × '+r.cells[4].textContent+' мм; количество: '+r.cells[5].textContent+'; материал: '+r.cells[6].textContent;};});
Array.prototype.forEach.call(headers,function(h,i){h.onclick=function(){dir=col===i?-dir:1;col=i;Array.prototype.forEach.call(headers,function(x){x.classList.remove('sorted');});h.classList.add('sorted');h.setAttribute('data-arrow',dir===1?'↑':'↓');var a=Array.prototype.slice.call(body.rows);a.sort(function(x,y){var u=x.cells[i].textContent,v=y.cells[i].textContent;return dir*((i===1||i===6)?u.localeCompare(v,'ru'):Number(u.replace(',','.'))-Number(v.replace(',','.')));});a.forEach(function(r){body.appendChild(r);});};});
})();
</script></body></html>
    HTML
    @spec_dialog.close if @spec_dialog && @spec_dialog.visible?
    dialog = UI::HtmlDialog.new(:dialog_title=>'MySketchUp — Спецификация', :preferences_key=>'BVL.MySketchUp.Specification', :scrollable=>false, :resizable=>true, :width=>760, :height=>[[220+rows.length*28,340].max,640].min, :min_width=>560, :min_height=>300, :style=>UI::HtmlDialog::STYLE_DIALOG)
    @spec_dialog = dialog
    dialog.set_html(html)
    dialog.add_action_callback('export_csv') { |ctx| csv_export_rows(rows,accessories) }
    model = Sketchup.active_model
    tool = ReportHighlightTool.new
    dialog.add_action_callback('clear_highlight') { |ctx| tool.parts=[]; model.active_view.invalidate }
    dialog.add_action_callback('highlight_part') do |ctx, index|
      if Sketchup.active_model == model && roots.all? { |r| r.valid? } && index.is_a?(Numeric) && index.to_i.between?(0,groups.length-1)
        tool.parts = groups[index.to_i]
        model.tools.push_tool(tool) unless tool.active
        model.active_view.invalidate
      end
    end
    dialog.set_on_closed do
      tool.parts = []
      model.tools.pop_tool if tool.active
      model.active_view.invalidate
    end
    dialog.add_action_callback('close_report') { |ctx| dialog.close }
    dialog.show
  rescue StandardError => e
    UI.messagebox(e.message)
  end
  def self.csv_export
    name,pairs,summary,roots=scan_scope
    return unless UI.messagebox(summary+"\n\nСохранить CSV?",MB_YESNO)==IDYES
    items=pairs.map { |pair| pair[1] }
    csv_export_rows(report_rows(items.select { |p| part_record?(p) }),items.reject { |p| part_record?(p) })
  rescue StandardError => e
    UI.messagebox(e.message)
  end
  def self.csv_export_rows(report,accessories=[])
    path = UI.savepanel('Сохранить спецификацию', '', 'parts.csv')
    return unless path
    path += '.csv' unless path.downcase.end_with?('.csv')
    return if File.exist?(path) && UI.messagebox('Заменить файл?', MB_YESNO) != IDYES
    rows = [['Деталь','Длина, мм','Ширина, мм','Толщина, мм','Количество','Материал']] + report
    unless accessories.empty?
      rows += [['Категория','Наименование','Типоразмер','Артикул','Количество']]
      rows += accessory_rows(accessories).map { |r| [r[0]=='fastener' ? 'Крепёж' : 'Фурнитура']+r[1,4] }
    end
    content = rows.map { |row| row.map { |v| t = v.is_a?(Numeric) ? v.to_s.sub('.', ',') : v.to_s; t = "'" + t if t =~ /\A\s*[=+@-]/ && !v.is_a?(Numeric); '"' + t.gsub('"','""') + '"' }.join(';') }.join("\r\n")
    File.open(path,'wb') { |f| f.write("\uFEFF" + content + "\r\n") }
    UI.messagebox('Спецификация сохранена')
  rescue StandardError => e
    UI.messagebox(e.message)
  end
  def self.material
    name,pairs,summary,roots=scan_scope
    return unless UI.messagebox(summary+"\n\nНазначить материалы? Общая геометрия получает один материал на группу.",MB_YESNO)==IDYES
    groups=pairs.select { |pair| part_record?(pair[1]) }.map { |pair| pair[0] }.uniq { |g| g.entityID }
    raise 'Нет мебельных деталей' if groups.empty?
    values = groups.map { |g| g.get_attribute('Konstruktor','material','') }
    labels = groups.each_with_index.map { |g,i| "#{i+1}. #{g.name} ID #{g.entityID} (деталей: #{pairs.count { |p| p[0].entityID==g.entityID }})" }
    result = UI.inputbox(labels, values, 'Материалы деталей')
    return unless result
    model = Sketchup.active_model
    started = false
    model.start_operation('MySketchUp: материалы',true); started = true
    groups.each_with_index { |g,i| g.set_attribute('Konstruktor','material',result[i].to_s[0,120]) }
    model.commit_operation; started = false
  rescue StandardError => e
    model.abort_operation if started
    UI.messagebox(e.message)
  end
  def self.dimensions
    model = Sketchup.active_model
    started = false
    raise 'Выйдите из режима редактирования группы' if model.active_path
    sel = model.selection.to_a
    raise 'Выберите одну группу или компонент' unless sel.length == 1 && (sel[0].is_a?(Sketchup::Group) || sel[0].is_a?(Sketchup::ComponentInstance))
    root = sel[0]
    b = root.bounds; p = b.min; q = b.max
    offset = 80.mm
    started = false
    model.start_operation('MySketchUp: габариты',true); started = true
    model.entities.grep(Sketchup::Group).each { |old| old.erase! if old.get_attribute('Konstruktor', 'dimension_owner', -1) == root.persistent_id }
    g = model.entities.add_group; g.name = 'Габариты: ' + root.name
    g.set_attribute('Konstruktor', 'dimension_owner', root.persistent_id)
    e = g.entities
    e.add_dimension_linear([p.x,p.y,p.z],[q.x,p.y,p.z],[0,-offset,0])
    e.add_dimension_linear([q.x,p.y,p.z],[q.x,q.y,p.z],[offset,0,0])
    e.add_dimension_linear([p.x,p.y,p.z],[p.x,p.y,q.z],[-offset,-offset,0])
    model.commit_operation; started = false
    model.active_view.zoom_extents
  rescue StandardError => e
    model.abort_operation if started
    UI.messagebox(e.message)
  end
  require File.join(File.dirname(__FILE__), 'updater.rb')
  require File.join(File.dirname(__FILE__), 'geometry.rb')
  require File.join(File.dirname(__FILE__), 'diagnostic.rb')
  require File.join(File.dirname(__FILE__), 'inventory.rb')
  require File.join(File.dirname(__FILE__), 'restart.rb')
  require File.join(File.dirname(__FILE__), 'export_scope.rb')
  require File.join(File.dirname(__FILE__), 'object_properties.rb')
  require File.join(File.dirname(__FILE__), 'accessories.rb')
  unless file_loaded?(__FILE__)
    menu = UI.menu('Plugins').add_submenu('MySketchUp')
    toolbar = UI::Toolbar.new("MySketchUp v#{UPDATE_VERSION}")
    [['Загрузить модель JSON',:import,'import'],['Сохранить модель JSON',:export,'export'],['Спецификация',:specification,'list'],['Габаритные размеры',:dimensions,'dimension'],['Материалы деталей',:material,'material'],['Экспорт спецификации CSV',:csv_export,'csv'],["Проверить обновления (#{UPDATE_VERSION})",:check_update,'update']].each do |label,action,icon|
      cmd = UI::Command.new(label) { BVLKonstruktor.send(action) }
      cmd.tooltip = label
      cmd.status_bar_text = label
      cmd.small_icon = File.join(File.dirname(__FILE__),'icons',icon+'_16.png')
      cmd.large_icon = File.join(File.dirname(__FILE__),'icons',icon+'_24.png')
      menu.add_item(cmd); toolbar.add_item(cmd)
    end
    menu.add_item('О программе') { UI.messagebox("MySketchUp #{UPDATE_VERSION}") }
    menu.add_item('Восстановить резервную копию') { restore_backup }
    menu.add_item('Проверка модели') { diagnose_model }
    menu.add_item('Проверка деталей') { diagnose_scope }
    menu.add_item('Состав модели') { inventory }
    menu.add_item('Свойства объекта') { object_properties }
    menu.add_item('Перезапустить SketchUp') { restart_sketchup }
    toolbar.show
    UI.start_timer(4, false) { BVLKonstruktor.check_update(true) }
    file_loaded(__FILE__)
  end
end
