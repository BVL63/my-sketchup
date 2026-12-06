# encoding: UTF-8
module BVLKonstruktor
  def self.part_record?(p)
    p['category'].nil? || p['category']=='part'
  end
  def self.accessory_record(node,tr)
    category=object_category(node)
    raise "Неизвестная категория ID #{node.entityID}" unless ['fastener','hardware'].include?(category)
    name=node.get_attribute('Konstruktor','object_name','').to_s.strip
    raise "Не указано наименование ID #{node.entityID}" if name.empty?
    origin=tr.origin
    {'category'=>category,'name'=>name,'type_size'=>node.get_attribute('Konstruktor','object_size','').to_s,'code'=>node.get_attribute('Konstruktor','object_code','').to_s,'origin'=>[origin.x,origin.y,origin.z].map { |v| (v.to_f*25.4).round(6) },'transform'=>tr.to_a.map { |v| v.to_f },'transform_units'=>'inch','geometry'=>'reference_only'}
  end
  def self.accessory_rows(items)
    counts={}
    items.each do |p|
      key=[p['category'],p['name'],p['type_size'],p['code']]
      counts[key]=(counts[key]||0)+1
    end
    counts.map { |k,v| k+[v] }.sort_by { |r| r[0,4] }
  end
  def self.accessory_html(items,category)
    rows=accessory_rows(items).select { |r| r[0]==category }
    body=rows.each_with_index.map do |r,i|
      '<tr>'+([i+1]+r[1,4]).map { |v| '<td>'+html_escape(v)+'</td>' }.join+'</tr>'
    end.join
    body='<tr><td colspan="5">Нет объектов</td></tr>' if rows.empty?
    '<table class="accessory"><colgroup><col style="width:32px"><col><col style="width:125px"><col style="width:125px"><col style="width:48px"></colgroup><thead><tr><th>№</th><th>Наименование</th><th>Типоразмер</th><th>Артикул</th><th>Кол.</th></tr></thead><tbody>'+body+'</tbody></table>'
  end
end
