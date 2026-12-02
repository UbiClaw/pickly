# Pickly 사진첩과 기능 화면

웹 사진첩과 앱 캡처에는 가로 3:2 사진 네 장을 사용한다. 서울과 평택이 두 장씩이며, 별점은 사진첩에서 붙인 값이다.

| 사진 | 장소 | 출처 |
| --- | --- | --- |
| 01 깐부치킨에서 건배 | 서울 삼성동 | 조선영상실록, [세계를 주도하는 CEO ‘치맥회동’](https://www.youtube.com/watch?v=W7eWHfQmKEw&t=31s), 31.8초. [CC BY](https://creativecommons.org/licenses/by/4.0/deed.ko). 이재용·젠슨 황·정의선이 잔을 드는 장면을 잘라 사용했다. |
| 02 서울대에서 강연하는 젠슨 황 | 서울 관악 | 서울대학교, [서울대 찾은 젠슨 황 CEO, 학생들에게 AI시대의 가능성 전해](https://www.snu.ac.kr/snunow/snu_story?bbsidx=171143&md=v). 2026년 6월 8일 해동첨단공학관의 ‘Build-a-Claw @ SNU’ 강연. |
| 03 평택 연단에 선 이재용 | 평택 | 코리아타임스 서재훈 기자, [평택 캠퍼스 방문 환영사 현장 사진](https://www.koreatimes.co.kr/business/companies/20220601/lee-jae-yong-expands-presence-in-business-scene-once-again). 2022년 5월 20일 삼성전자 평택 캠퍼스. |
| 04 평택에서 나눈 악수 | 평택 | 연합뉴스 촬영, [강남타임스 게재 사진](https://www.kangnamtimes.com/business/article/72742/). 2022년 5월 20일 삼성전자 평택 캠퍼스를 방문한 조 바이든과 이재용. |

웹에는 [사진 정보](../website/photo-info.html)를 한 곳에 모았다.

## 기능 화면

Pickly 화면에 위 네 장의 사본과 예시 별점·인물·위치 정보를 불러왔다. 사이트 기능 화면은 라이트 모드로, README 미리보기는 다크 모드로 캡처했다. 이미지는 Retina 해상도의 무손실 WebP로 저장했다.

| 파일 | 해상도 | 화면 |
| --- | --- | --- |
| `images/feature-browse.webp` | 2120 × 1750px | 이름순으로 네 장의 사진과 별점, 태그를 함께 보기 |
| `images/feature-search.webp` | 2120 × 1300px | ‘젠슨 황’을 검색해 깐부치킨과 서울대 강연 사진 두 장 찾기 |
| `images/feature-classify.webp` | 2640 × 1780px | 깐부치킨 사진을 선택해 오른쪽 분류 편집 패널에서 별점·사람·위치 확인하기 |

사이트 기능 갤러리는 `website/assets/features/`의 동일한 이미지를 사용한다. README의 `.github/site-preview.webp`는 사진첩의 다크 모드 화면이다. 웹 사진첩의 검색·필터는 `website/assets/album/`의 개별 사진으로 동작한다.
