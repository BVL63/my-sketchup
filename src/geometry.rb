# encoding: UTF-8
module BVLKonstruktor
  def self.helper_entity?(e)
    e.is_a?(Sketchup::Dimension) || e.is_a?(Sketchup::ConstructionLine) ||
      e.is_a?(Sketchup::ConstructionPoint) || dimension_group?(e)
  end
  def self.geometry_parts(node, transform, entities)
    faces = entities.grep(Sketchup::Face)
    edges = entities.grep(Sketchup::Edge)
    label = node.get_attribute('Konstruktor','object_name','').to_s.strip
    label = node.name.to_s if label.empty?
    label = 'ID ' + node.entityID.to_s if label.empty?
    raise "Неподдерживаемые объекты: #{label}" unless faces.length + edges.length == entities.length
    raise "Отсутствует геометрия: #{label}" if edges.empty? || faces.empty?
    remaining = {}
    edges.each { |e| remaining[e.entityID] = e }
    bodies = []
    until remaining.empty?
      first = remaining.values.first
      remaining.delete(first.entityID)
      body = [first]
      i = 0
      while i < body.length
        body[i].vertices.each do |v|
          v.edges.each do |e|
            if found=remaining.delete(e.entityID)
              body << found
            end
          end
        end
        i += 1
      end
      set = {}
      body.each { |e| set[e.entityID] = true }
      fs = faces.select { |f| f.edges.all? { |e| set[e.entityID] } }
      bodies << [body,fs]
    end
    assigned=bodies.flat_map { |p| p[1] }.map { |f| f.entityID }
    missing=faces.reject { |f| assigned.include?(f.entityID) }
    unless missing.empty? || assigned.length==faces.length
      raise "Неполная геометрия: #{label}; граней #{faces.length}, распределено #{assigned.length}; нераспределённые ID: #{missing.map { |f| f.entityID }.first(20).join(', ')}"
    end
    raise "Неоднозначное распределение граней: #{label}" unless missing.empty? && assigned.length==faces.length
    bodies.each_with_index.map do |body,i|
      box_part(node,transform,body[0],body[1],bodies.length > 1 ? label + ' / ' + (i+1).to_s : label)
    end
  end
  def self.box_part(node, transform, edges, faces, label)
    fail_box = lambda { raise "Непрямоугольное или соединённое тело: #{label} (#{faces.length} граней, #{edges.length} рёбер)" }
    fail_box.call unless faces.length == 6 && edges.length == 12 && faces.all? { |f| f.loops.length == 1 && f.vertices.length == 4 }
    fail_box.call unless edges.all? { |e| e.faces.length == 2 }
    vertices = edges.flat_map { |e| e.vertices }.uniq
    fail_box.call unless vertices.length == 8
    points = {}
    vertices.each { |v| points[v] = v.position.transform(transform) }
    base = vertices.first
    origin = points[base]
    adjacent = edges.select { |e| e.vertices.include?(base) }
    fail_box.call unless adjacent.length == 3
    vectors = adjacent.map { |e| points[(e.vertices - [base]).first] - origin }
    fail_box.call unless vectors.all? { |v| v.length.to_f > 0.0001 }
    axes = vectors.map { |v| v.normalize }
    fail_box.call unless [[0,1],[0,2],[1,2]].all? { |i,j| axes[i].dot(axes[j]).abs < 0.000001 }
    if axes[0].cross(axes[1]).dot(axes[2]) < 0
      axes[1],axes[2] = axes[2],axes[1]
      vectors[1],vectors[2] = vectors[2],vectors[1]
    end
    size = vectors.map { |v| v.length.to_f*25.4 }
    corners = {}
    points.each do |v,pt|
      delta = pt-origin
      bits = axes.each_with_index.map do |a,i|
        q = delta.dot(a)*25.4
        if q.abs < 0.001 then 0
        elsif (q-size[i]).abs < 0.001 then 1
        else fail_box.call
        end
      end
      corners[v] = bits
    end
    fail_box.call unless corners.values.uniq.length == 8
    fail_box.call unless edges.all? { |e| a,b=e.vertices.map { |v| corners[v] }; (0..2).count { |i| a[i]!=b[i] } == 1 }
    fail_box.call unless faces.all? { |f| a=f.vertices.map { |v| corners[v] }; (0..2).count { |i| a.map { |q| q[i] }.uniq.length == 1 } == 1 }
    origin_mm = [origin.x,origin.y,origin.z].map { |v| (v.to_f*25.4).round(6) }
    size = size.map { |v| v.round(6) }
    vector(origin_mm,false); vector(size,true)
    part = {'name'=>label[0,120], 'origin'=>origin_mm, 'size'=>size, 'axes'=>axes.map { |v| [v.x,v.y,v.z].map { |n| n.to_f.round(12) } }}
    material = node.get_attribute('Konstruktor','material','').to_s
    part['material'] = material unless material.empty?
    raise "Материалы на гранях не поддерживаются: #{label}" if faces.any? { |f| f.material || f.back_material }
    mat = node.material
    if mat
      raise "Текстура или прозрачность не поддерживается: #{label}" if mat.texture || mat.alpha < 0.99999
      c=mat.color; part['color']=[c.red,c.green,c.blue]
    end
    part
  end
  def self.export_part(node,transform)
    parts=geometry_parts(node,transform,contents(node).to_a.reject { |e| helper_entity?(e) })
    raise 'В компоненте несколько тел' unless parts.length == 1
    parts.first
  end
  def self.collect_parts(node,transform,pairs,depth=0)
    raise 'Слишком глубокая вложенность' if depth > 64
    return if dimension_group?(node)
    if object_category(node)!='part'
      pairs << [node,accessory_record(node,transform)]
      return
    end
    es=contents(node).to_a.reject { |e| helper_entity?(e) }
    nested=es.select { |e| group_like?(e) }
    raw=es.reject { |e| group_like?(e) }
    raise "Материал общей группы не поддерживается: #{node.name}" if !nested.empty? && node.material
    unless raw.empty?
      geometry_parts(node,transform,raw).each { |p| pairs << [node,p] }
    end
    nested.each { |e| collect_parts(e,transform*e.transformation,pairs,depth+1) }
    raise 'Слишком много деталей' if pairs.length > 1000
  end
  def self.part_axes(value)
    return nil if value.nil?
    raise 'Неверные оси детали' unless value.is_a?(Array) && value.length == 3 && value.all? { |v| v.is_a?(Array) && v.length == 3 && v.all? { |n| n.is_a?(Numeric) && n.to_f.finite? } }
    a=value.map { |v| Geom::Vector3d.new(v) }
    raise 'Неверные оси детали' unless a.all? { |v| (v.length.to_f-1).abs < 0.000001 } && [[0,1],[0,2],[1,2]].all? { |i,j| a[i].dot(a[j]).abs < 0.000001 } && a[0].cross(a[1]).dot(a[2]) > 0.999999
    a
  end
  def self.part_transform(origin,axes)
    return Geom::Transformation.translation(origin) unless axes
    Geom::Transformation.axes(Geom::Point3d.new(origin),axes[0],axes[1],axes[2])
  end
end
