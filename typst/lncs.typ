// LNCS-style layout (Springer 155x235 mm page, 122x193 mm text block, 10 pt).

#let lncs(title: [], authors: (), abstract: none, keywords: (), body) = {
  set document(title: title, author: authors.map(a => a.name))
  set page(width: 155mm, height: 235mm, margin: (x: 16.5mm, y: 21mm), numbering: "1")
  set text(font: ("Times New Roman", "Libertinus Serif"), size: 10pt, lang: "en")
  set par(justify: true, leading: 0.55em, spacing: 0.55em, first-line-indent: 1.5em)

  set heading(numbering: "1.1")
  show heading: it => {
    let size = if it.level == 1 { 12pt } else { 10pt }
    set text(size: size, weight: "bold", style: if it.level >= 3 { "italic" } else { "normal" })
    set par(first-line-indent: 0em)
    block(above: if it.level == 1 { 1.8em } else { 1.3em }, below: 0.8em, sticky: true)[
      #if it.numbering != none { counter(heading).display(it.numbering); h(0.8em) }#it.body
    ]
  }
  show figure.caption: set text(size: 9pt)
  show figure.caption: set align(center)
  set figure(gap: 0.8em)
  show bibliography: set text(size: 8pt)
  show bibliography: set par(first-line-indent: 0em, spacing: 0.4em)
  show bibliography: set heading(numbering: none)

  // Title block
  align(center)[
    #set par(first-line-indent: 0em)
    #v(0.5em)
    #text(size: 14pt, weight: "bold", title)
    #v(1.2em)
    #text(size: 10pt, authors.map(a => a.name).join(", ", last: " and "))
    #v(0.8em)
    #set text(size: 9pt)
    #for a in authors [
      #a.institute, #a.address \
      #raw(a.email)
    ]
  ]
  v(1.5em)

  if abstract != none {
    pad(x: 1cm)[
      #set text(size: 9pt)
      #set par(first-line-indent: 0em)
      *Abstract.* #abstract
      #if keywords.len() > 0 [
        #v(0.4em)
        *Keywords:* #keywords.join(" · ")
      ]
    ]
    v(1em)
  }

  body
}
