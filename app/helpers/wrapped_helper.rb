# frozen_string_literal: true
# Watercolor washes behind the Wrapped cards: a few loose blots and drips, painted by the SVG filters in
# users/_wrapped_filters. Each card gets its own layout from a fixed seed, so a card looks the same every visit.
module WrappedHelper
  WASH_FILTERS = 3

  def wrapped_wash(seed)
    rng = Random.new(seed + 1)
    shapes = [
      # a large wash bleeding in from a top corner
      wash_blot(rng, 0, left: rng.rand(0.0..1.0) < 0.5 ? rng.rand(0..120) : rng.rand(280..400), top: rng.rand(-40..90), radius: rng.rand(140..200)),
      # a second one from the bottom
      wash_blot(rng, 1, left: rng.rand(40..360), top: rng.rand(620..740), radius: rng.rand(120..180)),
      # a smaller glaze somewhere along the sides
      wash_blot(rng, 2, left: rng.rand(0.0..1.0) < 0.5 ? rng.rand(-30..40) : rng.rand(360..430), top: rng.rand(250..480), radius: rng.rand(60..110)),
    ]
    # splatter, kept to the top and bottom where there is no text
    shapes += Array.new(rng.rand(3..7)) do
      cy = rng.rand(0.0..1.0) < 0.5 ? rng.rand(30..120) : rng.rand(600..680)
      tag.circle(cx: rng.rand(20..380), cy: cy, r: rng.rand(2.0..8.0).round(1), class: "wrapped-wash-#{rng.rand(0..2)}")
    end

    tag.svg(class: 'wrapped-wash', viewBox: '0 0 400 700', preserveAspectRatio: 'xMidYMid slice', aria: { hidden: true }, focusable: 'false') do
      tag.g(filter: "url(#wrapped-watercolor-#{seed % WASH_FILTERS})") { safe_join(shapes) }
    end
  end

  private

  def wash_blot(rng, layer, left:, top:, radius:)
    tag.ellipse(
      cx: left, cy: top,
      rx: radius, ry: (radius * rng.rand(0.6..1.0)).round,
      transform: "rotate(#{rng.rand(-40..40)} #{left} #{top})",
      class: "wrapped-wash-#{layer}",
    )
  end
end
