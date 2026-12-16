import Foundation

/// 表示言語。初回はiPhoneの言語設定に合わせる
enum Lang {
    static let key = "lang"

    /// 対応言語（iPhoneユーザーが多い国の順）
    static let all: [(code: String, name: String)] = [
        ("en", "English"), ("zh-Hans", "简体中文"), ("ja", "日本語"), ("de", "Deutsch"),
        ("fr", "Français"), ("pt-BR", "Português"), ("ko", "한국어"), ("es", "Español"),
    ]

    static func registerDefault() {
        guard UserDefaults.standard.string(forKey: key) == nil else { return }
        UserDefaults.standard.set(match(Locale.preferredLanguages.first ?? "en"), forKey: key)
    }

    /// iPhoneの言語 → 対応言語のどれか（なければ英語）
    static func match(_ pref: String) -> String {
        let p = pref.lowercased()
        if p.hasPrefix("ja") { return "ja" }
        if p.hasPrefix("zh") { return "zh-Hans" }
        if p.hasPrefix("ko") { return "ko" }
        if p.hasPrefix("de") { return "de" }
        if p.hasPrefix("fr") { return "fr" }
        if p.hasPrefix("es") { return "es" }
        if p.hasPrefix("pt") { return "pt-BR" }
        return "en"
    }

    static var current: String { UserDefaults.standard.string(forKey: key) ?? "ja" }
    static var isEnglish: Bool { current == "en" }

    static func name(_ code: String) -> String { all.first { $0.code == code }?.name ?? code }

    /// 日本語・英語以外の訳（英語の文言 → [简体中文, 한국어, Deutsch, Français, Español, Português]）
    static let column: [String: Int] = ["zh-Hans": 0, "ko": 1, "de": 2, "fr": 3, "es": 4, "pt-BR": 5]
    static let table: [String: [String]] = [
        "Cat paw prints": ["猫爪印", "고양이 발자국", "Katzenpfoten", "Empreintes de chat", "Huellas de gato", "Pegadas de gato"],
        "Dog paw prints": ["狗爪印", "강아지 발자국", "Hundepfoten", "Empreintes de chien", "Huellas de perro", "Pegadas de cachorro"],
        "Dots (heart)": ["圆点（爱心）", "도트(하트)", "Punkte (Herz)", "Points (cœur)", "Puntos (corazón)", "Pontos (coração)"],
        "Dots (star)": ["圆点（星星）", "도트(별)", "Punkte (Stern)", "Points (étoile)", "Puntos (estrella)", "Pontos (estrela)"],
        "Decoration": ["装饰", "데코레이션", "Dekoration", "Décoration", "Decoración", "Decoração"],
        "Block": ["方块", "블록", "Block", "Bloc", "Bloque", "Bloco"],
        "Check": ["格纹", "체크", "Karo", "Vichy", "Cuadros", "Xadrez"],
        "Stripe": ["条纹", "스트라이프", "Streifen", "Rayures", "Rayas", "Listras"],
        "Paisley": ["佩斯利", "페이즐리", "Paisley", "Cachemire", "Cachemira", "Paisley"],
        "Camouflage": ["迷彩", "위장무늬", "Camouflage", "Camouflage", "Camuflaje", "Camuflagem"],
        "Lace": ["蕾丝", "레이스", "Spitze", "Dentelle", "Encaje", "Renda"],
        "Greek key": ["回纹", "뇌문", "Mäander", "Grecque", "Greca", "Grega"],
        "Bubble dots": ["泡泡圆点", "버블 도트", "Blasenpunkte", "Pois bulles", "Lunares burbuja", "Bolinhas bolha"],
        "Zebra": ["斑马纹", "얼룩말 무늬", "Zebra", "Zèbre", "Cebra", "Zebra"],
        "Tiger": ["虎纹", "호랑이 무늬", "Tiger", "Tigre", "Tigre", "Tigre"],
        "Leopard": ["豹纹", "표범 무늬", "Leopard", "Léopard", "Leopardo", "Onça"],
        "Giraffe": ["长颈鹿纹", "기린 무늬", "Giraffe", "Girafe", "Jirafa", "Girafa"],
        "Cow": ["奶牛纹", "젖소 무늬", "Kuh", "Vache", "Vaca", "Vaca"],
        "Snake": ["蛇纹", "뱀 무늬", "Schlange", "Serpent", "Serpiente", "Cobra"],
        ": ": ["：", "：", ": ", " : ", ": ", ": "],
        "Brush": ["画笔", "브러시", "Pinsel", "Pinceau", "Pincel", "Pincel"],
        "Metallic": ["金属", "메탈릭", "Metallic", "Métallique", "Metálico", "Metálico"],
        "Ink brush": ["毛笔", "붓", "Tuschepinsel", "Pinceau à encre", "Pincel de tinta", "Pincel de tinta"],
        "Calligraphy brush": ["书法笔", "캘리그래피 브러시", "Kalligrafiepinsel", "Pinceau calligraphie", "Pincel caligráfico", "Pincel caligráfico"],
        "Airbrush": ["喷枪", "에어브러시", "Airbrush", "Aérographe", "Aerógrafo", "Aerógrafo"],
        "Marker": ["马克笔", "마커", "Marker", "Marqueur", "Marcador", "Marcador"],
        "Pencil": ["铅笔", "연필", "Bleistift", "Crayon", "Lápiz", "Lápis"],
        "Crayon": ["蜡笔", "크레용", "Wachsmalstift", "Craie grasse", "Crayón", "Giz de cera"],
        "Watercolor": ["水彩", "수채화", "Aquarell", "Aquarelle", "Acuarela", "Aquarela"],
        "Neon": ["霓虹", "네온", "Neon", "Néon", "Neón", "Neon"],
        "Ribbon": ["丝带", "리본", "Band", "Ruban", "Cinta", "Fita"],
        "Dots (simple)": ["圆点（简单）", "도트(심플)", "Punkte (einfach)", "Points (simples)", "Puntos (simple)", "Pontos (simples)"],
        "Dots (metallic)": ["圆点（金属）", "도트(메탈릭)", "Punkte (metallisch)", "Points (métalliques)", "Puntos (metálico)", "Pontos (metálicos)"],
        "Dots": ["圆点", "도트", "Punkte", "Points", "Puntos", "Pontos"],
        "Blocks (simple)": ["方块（简单）", "블록(심플)", "Blöcke (einfach)", "Blocs (simples)", "Bloques (simple)", "Blocos (simples)"],
        "Blocks (random)": ["方块（随机）", "블록(랜덤)", "Blöcke (zufällig)", "Blocs (aléatoires)", "Bloques (aleatorio)", "Blocos (aleatórios)"],
        "Blocks (metallic)": ["方块（金属）", "블록(메탈릭)", "Blöcke (metallisch)", "Blocs (métalliques)", "Bloques (metálico)", "Blocos (metálicos)"],
        "Slowly look around the place where you saved it": ["请缓慢环顾保存作品时所在的地方", "저장했던 장소를 천천히 둘러보세요", "Sieh dich langsam an dem Ort um, an dem du gespeichert hast", "Regardez lentement autour de l’endroit où vous avez enregistré", "Mira despacio alrededor del lugar donde lo guardaste", "Olhe devagar ao redor do lugar onde você salvou"],
        "Place in front": ["放在面前", "앞에 놓기", "Vor mir platzieren", "Placer devant", "Colocar delante", "Colocar na frente"],
        "Cancel": ["取消", "취소", "Abbrechen", "Annuler", "Cancelar", "Cancelar"],
        "Tap a line to select it": ["点击线条以选择", "선을 탭해서 선택", "Tippe auf eine Linie, um sie auszuwählen", "Touchez une ligne pour la sélectionner", "Toca una línea para seleccionarla", "Toque em uma linha para selecioná-la"],
        "Trace the screen to draw in space": ["在屏幕上划动，在空间中绘画", "화면을 따라 그려 공간에 그림을 그려요", "Zeichne mit dem Finger in den Raum", "Tracez sur l’écran pour dessiner dans l’espace", "Desliza por la pantalla para dibujar en el espacio", "Deslize na tela para desenhar no espaço"],
        "Erase all lines?": ["要清除所有线条吗？", "모든 선을 지울까요?", "Alle Linien löschen?", "Effacer toutes les lignes ?", "¿Borrar todas las líneas?", "Apagar todas as linhas?"],
        "Erase all": ["全部清除", "모두 지우기", "Alles löschen", "Tout effacer", "Borrar todo", "Apagar tudo"],
        "Erase and reset position": ["清除并重置位置", "지우고 위치 초기화", "Löschen und Position zurücksetzen", "Effacer et réinitialiser la position", "Borrar y restablecer posición", "Apagar e redefinir posição"],
        "Your current artwork will be cleared. Open the saved artwork?": ["当前作品将被清除。要打开已保存的作品吗？", "현재 작품이 지워집니다. 저장한 작품을 열까요?", "Dein aktuelles Werk wird gelöscht. Gespeichertes Werk öffnen?", "L’œuvre actuelle sera effacée. Ouvrir l’œuvre enregistrée ?", "Tu obra actual se borrará. ¿Abrir la obra guardada?", "Sua obra atual será apagada. Abrir a obra salva?"],
        "Open": ["打开", "열기", "Öffnen", "Ouvrir", "Abrir", "Abrir"],
        "Tap the start point": ["点击起点", "시작점을 탭", "Tippe auf den Startpunkt", "Touchez le point de départ", "Toca el punto inicial", "Toque no ponto inicial"],
        "Tap the end point": ["点击终点", "끝점을 탭", "Tippe auf den Endpunkt", "Touchez le point d’arrivée", "Toca el punto final", "Toque no ponto final"],
        "Adjust the bend, then tap Done": ["调整弯曲后点击“完成”", "휘어짐을 조정한 뒤 \"완료\"를 탭", "Krümmung anpassen, dann auf „Fertig“ tippen", "Ajustez la courbe, puis touchez OK", "Ajusta la curva y toca Listo", "Ajuste a curva e toque em OK"],
        "Switch language": ["切换语言", "언어 변경", "Sprache wechseln", "Changer de langue", "Cambiar idioma", "Mudar idioma"],
        "Save": ["保存", "저장", "Speichern", "Enregistrer", "Guardar", "Salvar"],
        "Open saved artwork": ["打开已保存的作品", "저장한 작품 열기", "Gespeichertes Werk öffnen", "Ouvrir l’œuvre enregistrée", "Abrir obra guardada", "Abrir obra salva"],
        "Save and open": ["保存与打开", "저장 및 열기", "Speichern und öffnen", "Enregistrer et ouvrir", "Guardar y abrir", "Salvar e abrir"],
        "Hide guide": ["隐藏辅助线", "보조선 숨기기", "Hilfslinien ausblenden", "Masquer le guide", "Ocultar guía", "Ocultar guia"],
        "Show guide": ["显示辅助线", "보조선 표시", "Hilfslinien einblenden", "Afficher le guide", "Mostrar guía", "Mostrar guia"],
        "Stop recording": ["停止录制", "녹화 중지", "Aufnahme stoppen", "Arrêter l’enregistrement", "Detener grabación", "Parar gravação"],
        "Record": ["录制", "녹화", "Aufnehmen", "Enregistrer une vidéo", "Grabar", "Gravar"],
        "Pen": ["笔", "펜", "Stift", "Stylo", "Pluma", "Caneta"],
        "Eraser": ["橡皮擦", "지우개", "Radierer", "Gomme", "Borrador", "Borracha"],
        "Edit mode": ["调整模式", "조정 모드", "Bearbeiten", "Mode édition", "Modo edición", "Modo de edição"],
        "Collapse panel": ["收起面板", "패널 접기", "Bereich einklappen", "Réduire le panneau", "Contraer panel", "Recolher painel"],
        "Expand panel": ["展开面板", "패널 펼치기", "Bereich ausklappen", "Agrandir le panneau", "Expandir panel", "Expandir painel"],
        "Group": ["编组", "그룹화", "Gruppieren", "Grouper", "Agrupar", "Agrupar"],
        "Ungroup": ["取消编组", "그룹 해제", "Gruppe lösen", "Dissocier", "Desagrupar", "Desagrupar"],
        "Hide help": ["隐藏说明", "설명 숨기기", "Hilfe ausblenden", "Masquer l’aide", "Ocultar ayuda", "Ocultar ajuda"],
        "Show help": ["显示说明", "설명 보기", "Hilfe einblenden", "Afficher l’aide", "Mostrar ayuda", "Mostrar ajuda"],
        "Tap a line to show its handles and icons. Drag on an empty spot to draw a box and select several lines. Top row: spin, flip, tilt. Bottom row: copy, paste, recolor, delete.": ["点击线条会显示圆点和操作图标。在空白处拖动画框可一次选择多条线。图标上排：横向旋转、纵向旋转、立体旋转；下排：复制、粘贴、改色、删除。", "선을 탭하면 동그라미와 조작 아이콘이 나타나요. 빈 곳을 드래그해 사각형으로 감싸면 여러 선을 한 번에 선택할 수 있어요. 위 줄: 가로 회전·세로 회전·입체 회전, 아래 줄: 복사·붙여넣기·색 변경·삭제.", "Tippe auf eine Linie, um Griffe und Symbole anzuzeigen. Ziehe auf einer freien Stelle ein Rechteck, um mehrere Linien auszuwählen. Obere Reihe: drehen, kippen, 3D-drehen. Untere Reihe: kopieren, einfügen, umfärben, löschen.", "Touchez une ligne pour afficher ses poignées et ses icônes. Faites glisser sur une zone vide pour tracer un cadre et sélectionner plusieurs lignes. En haut : pivoter, basculer, incliner. En bas : copier, coller, recolorer, supprimer.", "Toca una línea para ver sus controles e iconos. Arrastra en un espacio vacío para trazar un recuadro y seleccionar varias líneas. Arriba: girar, voltear, inclinar. Abajo: copiar, pegar, cambiar color, eliminar.", "Toque em uma linha para ver as alças e os ícones. Arraste em um espaço vazio para desenhar um retângulo e selecionar várias linhas. Em cima: girar, virar, inclinar. Embaixo: copiar, colar, mudar cor, excluir."],
        "Bend": ["弯曲", "휘어짐", "Krümmung", "Courbure", "Curvatura", "Curvatura"],
        "Done": ["完成", "완료", "Fertig", "OK", "Listo", "OK"],
        "Size": ["粗细", "굵기", "Größe", "Taille", "Grosor", "Espessura"],
        "Depth": ["深度", "깊이", "Tiefe", "Profondeur", "Profundidad", "Profundidade"],
        "Trace over the lines you want to erase": ["用手指划过要擦除的线条", "지우고 싶은 선을 손가락으로 따라 그리세요", "Fahre über die Linien, die du löschen willst", "Passez sur les lignes à effacer", "Pasa el dedo sobre las líneas que quieras borrar", "Passe o dedo sobre as linhas que quer apagar"],
        "Change color of selected lines": ["更改所选线条的颜色", "선택한 선의 색 변경", "Farbe der Auswahl ändern", "Changer la couleur de la sélection", "Cambiar color de lo seleccionado", "Mudar cor da seleção"],
        "Close": ["关闭", "닫기", "Schließen", "Fermer", "Cerrar", "Fechar"],
        "Rainbow": ["彩虹", "무지개", "Regenbogen", "Arc-en-ciel", "Arcoíris", "Arco-íris"],
        "Gradient": ["渐变", "그라데이션", "Verlauf", "Dégradé", "Degradado", "Degradê"],
        "Brushes": ["画笔", "브러시", "Pinsel", "Pinceaux", "Pinceles", "Pincéis"],
        "Use 2 colors": ["使用2种颜色", "2색 사용", "2 Farben", "2 couleurs", "Usar 2 colores", "Usar 2 cores"],
        "Use 3 colors": ["使用3种颜色", "3색 사용", "3 Farben", "3 couleurs", "Usar 3 colores", "Usar 3 cores"],
        "Tap a circle to pick a color. − for 2 colors, + for 3.": ["点击圆圈选择颜色。− 为2色，+ 为3色。", "동그라미를 탭해 색을 고르세요. −는 2색, +는 3색.", "Tippe auf einen Kreis, um eine Farbe zu wählen. − für 2 Farben, + für 3.", "Touchez un cercle pour choisir une couleur. − pour 2 couleurs, + pour 3.", "Toca un círculo para elegir un color. − para 2 colores, + para 3.", "Toque em um círculo para escolher a cor. − para 2 cores, + para 3."],
        "Once per line": ["整条线一次", "선 전체에 한 번", "Einmal pro Linie", "Une fois par ligne", "Una vez por línea", "Uma vez por linha"],
        "Repeat": ["重复", "반복", "Wiederholen", "Répéter", "Repetir", "Repetir"],
        "Freehand": ["自由", "자유", "Freihand", "Main levée", "Libre", "Livre"],
        "Line": ["直线", "직선", "Linie", "Droite", "Recta", "Reta"],
        "Curve": ["曲线", "곡선", "Kurve", "Courbe", "Curva", "Curva"],
        "This device doesn't support AR": ["此设备不支持AR", "이 기기는 AR을 지원하지 않습니다", "Dieses Gerät unterstützt kein AR", "Cet appareil ne prend pas en charge la RA", "Este dispositivo no es compatible con RA", "Este aparelho não é compatível com RA"],
        "Couldn't start recording": ["无法开始录制", "녹화를 시작할 수 없습니다", "Aufnahme konnte nicht starten", "Impossible de démarrer l’enregistrement", "No se pudo iniciar la grabación", "Não foi possível iniciar a gravação"],
        "Saving video…": ["正在保存视频…", "동영상 저장 중…", "Video wird gespeichert…", "Enregistrement de la vidéo…", "Guardando video…", "Salvando vídeo…"],
        "Couldn't save the video": ["无法保存视频", "동영상을 저장할 수 없습니다", "Video konnte nicht gespeichert werden", "Impossible d’enregistrer la vidéo", "No se pudo guardar el video", "Não foi possível salvar o vídeo"],
        "Video saved to Photos": ["视频已保存到照片", "동영상을 사진에 저장했습니다", "Video in Fotos gespeichert", "Vidéo enregistrée dans Photos", "Video guardado en Fotos", "Vídeo salvo em Fotos"],
        "Saving to Photos isn't allowed": ["未允许保存到照片", "사진 저장이 허용되지 않았습니다", "Speichern in Fotos ist nicht erlaubt", "L’enregistrement dans Photos n’est pas autorisé", "No se permite guardar en Fotos", "Salvar em Fotos não está permitido"],
        "No saved artwork found": ["找不到已保存的作品", "저장한 작품이 없습니다", "Kein gespeichertes Werk gefunden", "Aucune œuvre enregistrée", "No hay ninguna obra guardada", "Nenhuma obra salva encontrada"],
        "No room data, so the artwork will be placed in front of you": ["没有房间数据，作品将放在你面前", "방 정보가 없어 작품을 앞에 놓습니다", "Keine Raumdaten – das Werk wird vor dir platziert", "Pas de données de la pièce : l’œuvre sera placée devant vous", "No hay datos de la habitación; la obra se colocará delante de ti", "Sem dados do ambiente; a obra será colocada à sua frente"],
        "Saved to Photos": ["已保存到照片", "사진에 저장했습니다", "In Fotos gespeichert", "Enregistré dans Photos", "Guardado en Fotos", "Salvo em Fotos"],
        "Nothing to save": ["没有可保存的线条", "저장할 선이 없습니다", "Nichts zu speichern", "Rien à enregistrer", "No hay nada que guardar", "Nada para salvar"],
        "Saving…": ["正在保存…", "저장 중…", "Wird gespeichert…", "Enregistrement…", "Guardando…", "Salvando…"],
        "Saved (it can return to the same spot when you reopen it)": ["已保存（重新打开时可回到原来的位置）", "저장했습니다(다시 열 때 같은 위치로 돌아갈 수 있어요)", "Gespeichert (beim Öffnen kehrt es an dieselbe Stelle zurück)", "Enregistré (il pourra revenir au même endroit à la réouverture)", "Guardado (podrá volver al mismo lugar al abrirlo)", "Salvo (pode voltar ao mesmo lugar ao reabrir)"],
        "Saved (not enough room data, so it will be placed in front of you when reopened)": ["已保存（房间数据不足，重新打开时将放在你面前）", "저장했습니다(방 정보가 부족해 다시 열 때 앞에 놓습니다)", "Gespeichert (zu wenige Raumdaten – beim Öffnen wird es vor dir platziert)", "Enregistré (données insuffisantes : il sera placé devant vous à la réouverture)", "Guardado (faltan datos de la habitación; se colocará delante de ti al abrirlo)", "Salvo (dados insuficientes; será colocado à sua frente ao reabrir)"],
        "Couldn't save": ["无法保存", "저장할 수 없습니다", "Speichern fehlgeschlagen", "Échec de l’enregistrement", "No se pudo guardar", "Não foi possível salvar"],
        "Artwork restored to its original spot": ["作品已回到原来的位置", "작품을 원래 위치로 되돌렸습니다", "Werk an die ursprüngliche Stelle zurückgesetzt", "Œuvre replacée à son emplacement d’origine", "Obra devuelta a su lugar original", "Obra restaurada no lugar original"],
        "Artwork placed in front of you": ["作品已放在你面前", "작품을 앞에 놓았습니다", "Werk vor dir platziert", "Œuvre placée devant vous", "Obra colocada delante de ti", "Obra colocada à sua frente"],
        "Group copied. Tap the paste icon to place it in the center of the screen": ["已复制编组。点击粘贴图标即可粘贴到屏幕中央", "그룹을 복사했습니다. 붙여넣기 아이콘을 탭하면 화면 가운데에 붙여넣어요", "Gruppe kopiert. Tippe auf Einfügen, um sie in der Bildschirmmitte zu platzieren", "Groupe copié. Touchez Coller pour le placer au centre de l’écran", "Grupo copiado. Toca Pegar para colocarlo en el centro de la pantalla", "Grupo copiado. Toque em Colar para colocá-lo no centro da tela"],
        "Copied. Tap the paste icon to place it in the center of the screen": ["已复制。点击粘贴图标即可粘贴到屏幕中央", "복사했습니다. 붙여넣기 아이콘을 탭하면 화면 가운데에 붙여넣어요", "Kopiert. Tippe auf Einfügen, um es in der Bildschirmmitte zu platzieren", "Copié. Touchez Coller pour le placer au centre de l’écran", "Copiado. Toca Pegar para colocarlo en el centro de la pantalla", "Copiado. Toque em Colar para colocá-lo no centro da tela"],
        "Tracking unavailable": ["无法追踪", "추적할 수 없습니다", "Tracking nicht verfügbar", "Suivi indisponible", "Seguimiento no disponible", "Rastreamento indisponível"],
        "Getting ready… move your phone slowly": ["准备中…请缓慢移动手机", "준비 중… 휴대폰을 천천히 움직여 주세요", "Wird vorbereitet … bewege dein iPhone langsam", "Préparation… déplacez lentement votre iPhone", "Preparando… mueve el iPhone despacio", "Preparando… mova o iPhone devagar"],
        "Moving too fast": ["移动太快", "너무 빨리 움직이고 있어요", "Zu schnelle Bewegung", "Mouvement trop rapide", "Te mueves demasiado rápido", "Movimento muito rápido"],
        "Point at a surface with more detail": ["请对准纹理更多的地方", "무늬가 더 많은 곳을 비춰 주세요", "Richte die Kamera auf eine strukturiertere Fläche", "Visez une surface plus texturée", "Apunta a una superficie con más detalle", "Aponte para uma superfície com mais detalhes"],
        "Relocalizing…": ["正在重新定位…", "위치를 다시 인식하는 중…", "Position wird neu erkannt…", "Relocalisation…", "Reubicando…", "Relocalizando…"],
        "Tracking is unstable": ["追踪不稳定", "추적이 불안정합니다", "Tracking ist instabil", "Suivi instable", "El seguimiento es inestable", "Rastreamento instável"]
    ]

    /// 「n本を選択中…」の文（%d に本数）
    static let selectedCount: [String: String] = [
        "ja": "%d本を選択中。タップで足したり外したりできます。「グループ化」すると、まとめて移動・回転・拡大縮小・コピー・色変更・削除できます。",
        "en": "%d lines selected. Tap to add or remove. Group them to move, rotate, resize, copy, recolor or delete together.",
        "zh-Hans": "已选择%d条线。点击可添加或移除。编组后可一起移动、旋转、缩放、复制、改色或删除。",
        "ko": "%d개 선택됨. 탭해서 추가하거나 뺄 수 있어요. 그룹화하면 한꺼번에 이동·회전·크기 조절·복사·색 변경·삭제할 수 있어요.",
        "de": "%d Linien ausgewählt. Tippe zum Hinzufügen oder Entfernen. Gruppiere sie, um sie gemeinsam zu bewegen, drehen, skalieren, kopieren, umzufärben oder zu löschen.",
        "fr": "%d lignes sélectionnées. Touchez pour ajouter ou retirer. Groupez-les pour les déplacer, pivoter, redimensionner, copier, recolorer ou supprimer ensemble.",
        "es": "%d líneas seleccionadas. Toca para añadir o quitar. Agrúpalas para moverlas, girarlas, redimensionarlas, copiarlas, cambiarles el color o eliminarlas juntas.",
        "pt-BR": "%d linhas selecionadas. Toque para adicionar ou remover. Agrupe-as para mover, girar, redimensionar, copiar, mudar a cor ou excluir juntas."
    ]
}

/// 日本語と英語の文言から、今の言語の文言を返す（ほかの言語は訳の表から）
func tr(_ ja: String, _ en: String) -> String {
    switch Lang.current {
    case "ja": return ja
    case "en": return en
    default:
        guard let col = Lang.column[Lang.current], let row = Lang.table[en], col < row.count else { return en }
        return row[col]
    }
}

/// あとで訳す文言（表示するたびに今の言語にする）
struct L10n: Equatable {
    let ja: String
    let en: String
    init(_ ja: String, _ en: String) { self.ja = ja; self.en = en }
    var text: String { tr(ja, en) }
}

/// 選んでいる線の本数の説明
func trSelected(_ n: Int) -> String {
    String(format: Lang.selectedCount[Lang.current] ?? Lang.selectedCount["en"] ?? "%d", n)
}
